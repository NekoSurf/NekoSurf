import 'package:flutter/material.dart';
import 'package:flutter_chan/board/favorite_model.dart';
import 'package:flutter_chan/bookmarks/bookmarks_model.dart';
import 'package:flutter_chan/history/history_model.dart';
import 'package:flutter_chan/history/watched_posts_model.dart';
import 'package:flutter_chan/home/dashboard.dart';
import 'package:flutter_chan/settings/app_icon.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/ui/dash_header.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The Boards tab, with NSFW boards shown each time, by the logo if [byLogo].
Future<SettingsProvider> _pumpBoards(
  WidgetTester tester, {
  required bool byLogo,
}) async {
  SharedPreferences.setMockInitialValues({});
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  final SettingsProvider settings = SettingsProvider(prefs);
  await settings.allowNSFW.set(true);
  await settings.nsfwEachSession.set(true);
  await settings.nsfwByLogo.set(byLogo);
  final WatchedPostsProvider watched = WatchedPostsProvider(prefs);
  addTearDown(watched.dispose);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<SettingsProvider>.value(value: settings),
        ChangeNotifierProvider<HistoryProvider>(
          create: (_) => HistoryProvider(prefs, settings),
        ),
        ChangeNotifierProvider<WatchedPostsProvider>.value(value: watched),
        ChangeNotifierProvider<FavoriteProvider>(
          create: (_) => FavoriteProvider(prefs),
        ),
        ChangeNotifierProvider<BookmarksProvider>(
          create: (_) => BookmarksProvider(prefs),
        ),
      ],
      child: const MaterialApp(home: Dashboard()),
    ),
  );
  await tester.pump();
  return settings;
}

final Finder _flame = find.byWidgetPredicate(
  (w) => w is DashIconButton && w.label == 'Show NSFW boards',
);

Future<void> _tapLogo(WidgetTester tester, int times) async {
  for (int i = 0; i < times; i++) {
    await tester.tap(find.byType(AppLogo));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('the flame shows NSFW boards; the logo does nothing', (
    tester,
  ) async {
    final SettingsProvider settings = await _pumpBoards(tester, byLogo: false);
    expect(_flame, findsOneWidget);

    await _tapLogo(tester, 3);
    expect(settings.nsfwSessionOn, isFalse);
  });

  testWidgets('with the flame hidden, three taps on the logo turn them on', (
    tester,
  ) async {
    final SettingsProvider settings = await _pumpBoards(tester, byLogo: true);
    expect(_flame, findsNothing);

    await _tapLogo(tester, 2);
    expect(settings.nsfwSessionOn, isFalse);
    await _tapLogo(tester, 1);
    expect(settings.nsfwSessionOn, isTrue);

    await _tapLogo(tester, 3);
    expect(settings.nsfwSessionOn, isFalse);
  });

  testWidgets('taps far apart do not count', (tester) async {
    final SettingsProvider settings = await _pumpBoards(tester, byLogo: true);

    for (int i = 0; i < 3; i++) {
      await tester.tap(find.byType(AppLogo));
      await tester.pump(const Duration(seconds: 1));
    }
    expect(settings.nsfwSessionOn, isFalse);
  });
}
