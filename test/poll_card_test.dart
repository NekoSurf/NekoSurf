import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter_chan/home/poll_card.dart';
import 'package:flutter_chan/home/polls.dart';
import 'package:flutter_chan/settings/backup.dart';
import 'package:flutter_chan/ui/dash_widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A server with one poll, counting votes as the Worker does.
class FakeServer {
  FakeServer({this.ended = false, this.text = false, this.down = false});

  bool ended;

  /// It asks a question to answer in words.
  final bool text;

  /// Votes fail.
  bool down;
  final Map<String, String> votes = {};
  final List<http.Request> requests = [];

  Map<String, Object?> poll(String install) {
    final String? mine = votes[install];
    if (text) {
      return {
        'id': 'missing',
        'question': 'What is missing?',
        'text': true,
        'options': <Object>[],
        'ends': DateTime.now().add(const Duration(days: 2)).toIso8601String(),
        'ended': ended,
        'mine': mine,
      };
    }
    final Map<String, int> results = {};
    for (final String o in votes.values) {
      results[o] = (results[o] ?? 0) + 1;
    }
    return {
      'id': 'icons',
      'question': 'Which icon should NekoSurf wear?',
      'options': [
        {'id': 'midnight', 'title': 'Midnight', 'icon': 'Midnight'},
        {'id': 'peek', 'title': 'Peek', 'image': '/polls/icons/peek.png'},
      ],
      'ends': DateTime.now().add(const Duration(days: 2)).toIso8601String(),
      'ended': ended,
      'mine': mine,
      if (ended || mine != null) 'results': results,
    };
  }

  late final MockClient client = MockClient((request) async {
    requests.add(request);
    if (request.url.path == '/v1/poll') {
      return http.Response(
        jsonEncode({'poll': poll(request.url.queryParameters['install']!)}),
        200,
      );
    }
    if (down) {
      return http.Response('{}', 500);
    }
    final Map<String, dynamic> body =
        jsonDecode(request.body) as Map<String, dynamic>;
    final String install = body['install'] as String;
    if (ended) {
      return http.Response(jsonEncode({'poll': poll(install)}), 410);
    }
    votes[install] = body[text ? 'text' : 'option'] as String;
    return http.Response(jsonEncode({'poll': poll(install)}), 200);
  });
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> pump(WidgetTester tester, FakeServer server) async {
    await tester.pumpWidget(
      CupertinoApp(
        home: CupertinoPageScaffold(
          child: SingleChildScrollView(
            child: PollCard(
              polls: Polls(client: server.client, server: 'https://polls'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('asks the question, without results till voted', (tester) async {
    final FakeServer server = FakeServer()..votes['someone-else'] = 'peek';
    await pump(tester, server);
    expect(find.text('Which icon should NekoSurf wear?'), findsOneWidget);
    expect(find.bySemanticsLabel('Peek'), findsOneWidget);
    expect(find.text('100%'), findsNothing);
  });

  testWidgets("shows an option's picture from the poll server", (tester) async {
    await pump(tester, FakeServer());
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is Image &&
            w.image is NetworkImage &&
            (w.image as NetworkImage).url ==
                'https://polls/polls/icons/peek.png',
      ),
      findsOneWidget,
    );
  });

  testWidgets('votes, then shows the results, and can change the vote', (
    tester,
  ) async {
    final FakeServer server = FakeServer()..votes['someone-else'] = 'peek';
    await pump(tester, server);

    await tester.tap(find.bySemanticsLabel('Midnight'));
    await tester.pumpAndSettle();
    expect(server.votes.values, containsAll(['midnight', 'peek']));
    expect(find.bySemanticsLabel('Midnight, 50%'), findsOneWidget);
    expect(find.textContaining('2 votes'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Peek, 50%'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Peek, 100%'), findsOneWidget);
  });

  testWidgets('sends only a random id for the install and the answer', (
    tester,
  ) async {
    final FakeServer server = FakeServer();
    await pump(tester, server);
    await tester.tap(find.bySemanticsLabel('Peek'));
    await tester.pumpAndSettle();

    final String install = (await SharedPreferences.getInstance()).getString(
      'polls.install',
    )!;
    expect(install, matches(RegExp(r'^[0-9a-f]{32}$')));
    // A backup restored on another phone mustn't make it the same voter.
    expect(isLocalPreference('polls.install'), isTrue);
    expect(server.requests.first.url.queryParameters, {
      'install': install,
      'text': '1',
    });
    expect(jsonDecode(server.requests.last.body), {
      'install': install,
      'poll': 'icons',
      'option': 'peek',
    });
  });

  testWidgets('an ended poll shows its results and takes no votes', (
    tester,
  ) async {
    final FakeServer server = FakeServer(ended: true)
      ..votes['someone-else'] = 'peek';
    await pump(tester, server);
    expect(find.text('POLL · ENDED'), findsOneWidget);
    expect(find.bySemanticsLabel('Peek, 100%'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Midnight, 0%'));
    await tester.pumpAndSettle();
    expect(server.requests.where((r) => r.method == 'POST'), isEmpty);
  });

  testWidgets('hidden with the cross, it stays hidden', (tester) async {
    final FakeServer server = FakeServer();
    await pump(tester, server);
    await tester.tap(find.bySemanticsLabel('Hide this poll'));
    await tester.pumpAndSettle();
    expect(find.text('Which icon should NekoSurf wear?'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await pump(tester, server);
    expect(find.text('Which icon should NekoSurf wear?'), findsNothing);
  });

  testWidgets('a question is answered in words, and the answer can change', (
    tester,
  ) async {
    final FakeServer server = FakeServer(text: true);
    await pump(tester, server);
    expect(find.text('QUESTION'), findsOneWidget);

    // Nothing written, nothing sent.
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();
    expect(server.votes, isEmpty);

    await tester.enterText(find.byType(CupertinoTextField), ' Posting ');
    await tester.pump();
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();
    expect(server.votes.values, ['Posting']);
    expect(jsonDecode(server.requests.last.body), {
      'install': server.votes.keys.single,
      'poll': 'missing',
      'text': 'Posting',
    });
    expect(find.text('Your answer'), findsOneWidget);
    expect(find.text('Posting'), findsOneWidget);
    expect(find.byType(CupertinoTextField), findsNothing);

    await tester.tap(find.text('Change'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(CupertinoTextField), 'Widgets');
    await tester.pump();
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();
    expect(server.votes.values, ['Widgets']);
    expect(find.text('Widgets'), findsOneWidget);
    expect(find.byType(CupertinoTextField), findsNothing);
  });

  testWidgets("an answer that couldn't be sent stays in the field", (
    tester,
  ) async {
    final FakeServer server = FakeServer(text: true, down: true);
    await pump(tester, server);
    await tester.enterText(find.byType(CupertinoTextField), 'Posting');
    await tester.pump();
    await tester.tap(find.text('Send'));
    await tester.pump();
    await tester.pump();
    expect(find.text("Couldn't send your answer"), findsOneWidget);
    expect(find.widgetWithText(CupertinoTextField, 'Posting'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));

    server.down = false;
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();
    expect(server.votes.values, ['Posting']);
  });

  testWidgets("shows nothing when the server can't be reached", (tester) async {
    await tester.pumpWidget(
      CupertinoApp(
        home: PollCard(
          polls: Polls(
            client: MockClient((_) async => throw http.ClientException('x')),
            server: 'https://polls',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(DashCard), findsNothing);
  });
}
