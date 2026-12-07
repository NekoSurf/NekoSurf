import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_chan/history/history_model.dart';
import 'package:flutter_chan/history/watched_posts_model.dart';
import 'package:flutter_chan/saved/saved_attachments_model.dart';
import 'package:flutter_chan/saved/saved_folders.dart';
import 'package:flutter_chan/settings/appearance_settings.dart';
import 'package:flutter_chan/settings/settings.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/settings/settings_widgets.dart';
import 'package:flutter_chan/thread/post_hiding.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/dash_scaffold.dart';
import 'package:flutter_chan/ui/holidays.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late SettingsProvider settings;
  late WatchedPostsProvider watched;

  // A day that's no holiday, whose colors would change what Theme offers.
  setUp(() => Holiday.clock = () => DateTime(2026, 11, 20));
  tearDown(() => Holiday.clock = DateTime.now);

  Future<void> pumpSettings(WidgetTester tester) async {
    PackageInfo.setMockInitialValues(
      appName: 'NekoSurf',
      packageName: 'nekosurf',
      version: '1.2.3',
      buildNumber: '4',
      buildSignature: '',
    );
    SharedPreferences.setMockInitialValues({});
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    settings = SettingsProvider(prefs);
    watched = WatchedPostsProvider(prefs);
    addTearDown(watched.dispose);

    // Tall enough for the whole page, so every row can be tapped.
    await tester.binding.setSurfaceSize(const Size(400, 6800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsProvider>.value(value: settings),
          ChangeNotifierProvider<WatchedPostsProvider>.value(value: watched),
          ChangeNotifierProvider<HistoryProvider>(
            create: (_) => HistoryProvider(prefs, settings),
          ),
          ChangeNotifierProvider<SavedAttachmentsProvider>(
            create: (_) => SavedAttachmentsProvider(
              prefs,
              syncFolders: () async => const SavedFolders(
                media: '/nonexistent/media',
                thumbnails: '/nonexistent/thumbnails',
              ),
            ),
          ),
        ],
        child: const MaterialApp(
          home: DashScaffold(title: 'Settings', slivers: [Settings()]),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('every setting is on the one page', (tester) async {
    await pumpSettings(tester);

    for (final String title in const [
      'Appearance',
      'Color',
      'Sort by',
      'Direction',
      'View',
      'Auto-scroll to last seen',
      'Layout',
      'Text size',
      'Image size',
      'Desuarchive',
      'archived.moe',
      'Start feed videos muted',
      'Data saver',
      "Use 4chan's file names",
      'Allow NSFW boards',
      'Turn on each time',
      'Cover NSFW images',
      'Show the Saved tab',
      'Keep saved files in the app',
      'Ask before saving to Photos',
      'Hide in the app switcher',
      'Track history',
      'Only while the app is open',
      'Show Continue reading',
      'Clear cache',
      'Sponsor NekoSurf',
      'Send feedback',
      'Privacy policy',
    ]) {
      expect(find.text(title), findsOneWidget, reason: title);
    }
    // The app's, and the theme's.
    expect(find.text('NekoSurf'), findsNWidgets(2));
    expect(find.text('View on GitHub'), findsOneWidget);
    expect(find.text('Sponsor'), findsOneWidget);
    // One for threads, one for posts.
    expect(find.text('Add filter'), findsNWidgets(2));
  });

  testWidgets('post filters are listed, and come off with a tap', (
    tester,
  ) async {
    await pumpSettings(tester);
    await settings.addPostFilter(PostFilter(PostFilterKind.name, 'Bob'));
    await settings.addPostFilter(PostFilter(PostFilterKind.country, 'France'));
    await tester.pump();
    expect(find.text('Bob'), findsOneWidget);
    expect(find.text('From France'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Remove Bob'));
    await tester.pump();
    expect(find.text('Bob'), findsNothing);
    expect(settings.postFilters, [
      PostFilter(PostFilterKind.country, 'France'),
    ]);
  });

  testWidgets('a post filter can be typed in', (tester) async {
    await pumpSettings(tester);

    await tester.tap(find.text('Add filter').last);
    await tester.pumpAndSettle();
    expect(find.text('Hide posts matching'), findsOneWidget);
    // The dialog's field, not the search field over the settings.
    await tester.enterText(find.byType(EditableText).last, 'crypto');
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();

    expect(settings.postFilters, [PostFilter(PostFilterKind.text, 'crypto')]);
    expect(find.text('“crypto”'), findsOneWidget);
  });

  testWidgets('searching shows only the settings that match', (tester) async {
    await pumpSettings(tester);
    final Finder search = find.widgetWithText(
      CupertinoSearchTextField,
      'Search settings',
    );

    await tester.enterText(search, 'history');
    await tester.pumpAndSettle();
    // Found by their titles and what they say.
    expect(find.text('Track history'), findsOneWidget);
    expect(find.text('Show Continue reading'), findsOneWidget);
    expect(find.text('Appearance'), findsNothing);
    // Groups with nothing found go; the card above the field stays.
    expect(find.text('THEME'), findsNothing);
    expect(find.text('View on GitHub'), findsOneWidget);

    // A group's title finds all of it.
    await tester.enterText(search, 'theme');
    await tester.pumpAndSettle();
    expect(find.text('Appearance'), findsOneWidget);
    expect(find.text('Color'), findsOneWidget);
    expect(find.text('Track history'), findsNothing);

    await tester.enterText(search, '');
    await tester.pumpAndSettle();
    expect(find.text('Appearance'), findsOneWidget);
    expect(find.text('Track history'), findsOneWidget);
    expect(find.text('View on GitHub'), findsOneWidget);
  });

  testWidgets('choices change right there', (tester) async {
    await pumpSettings(tester);

    await tester.tap(find.text('List'));
    await tester.pumpAndSettle();
    expect(settings.boardViewMode.value, ViewMode.list);

    await tester.tap(find.text('Flat'));
    await tester.pumpAndSettle();
    expect(settings.threadLayout.value, ThreadLayout.flat);

    // Its menu offers each size; the row says the one chosen.
    await tester.tap(find.text('Text size'));
    await tester.pumpAndSettle();
    for (final PostTextSize size in PostTextSize.values) {
      expect(find.text(size.title), findsWidgets, reason: size.title);
    }
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    await settings.postTextSize.set(PostTextSize.larger);
    await tester.pumpAndSettle();
    expect(find.text('Larger'), findsOneWidget);

    // So does Image size's.
    await tester.tap(find.text('Image size'));
    await tester.pumpAndSettle();
    for (final PostMediaSize size in PostMediaSize.values) {
      expect(find.text(size.title), findsWidgets, reason: size.title);
    }
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    await settings.postMediaSize.set(PostMediaSize.small);
    await tester.pumpAndSettle();
    expect(find.text('Small'), findsOneWidget);
  });

  testWidgets('an archive can be turned off, and is then not asked', (
    tester,
  ) async {
    await pumpSettings(tester);
    expect(find.text('/g/, /mlp/, /qb/ and 7 more'), findsOneWidget);
    expect(find.text('Every board'), findsOneWidget);
    expect(settings.archivesToAsk('g').map((a) => a.name), [
      'Desuarchive',
      'b4k',
      'archived.moe',
    ]);

    // The switch in its own row.
    final Finder moe = find.ancestor(
      of: find.text('archived.moe'),
      matching: find.byType(SettingsRow),
    );
    await tester.tap(
      find.descendant(of: moe, matching: find.byType(SettingsSwitch)),
    );
    await tester.pumpAndSettle();
    expect(settings.archivesOff.value, {'archived.moe'});
    expect(settings.archivesToAsk('g').map((a) => a.name), [
      'Desuarchive',
      'b4k',
    ]);

    // Kept for next time.
    final SettingsProvider again = SettingsProvider(
      await SharedPreferences.getInstance(),
    );
    addTearDown(again.dispose);
    expect(again.archivesOff.value, {'archived.moe'});
  });

  testWidgets('the theme is chosen right there', (tester) async {
    await pumpSettings(tester);
    // NekoSurf's own, first among them.
    expect(settings.themeColor.value, ThemeColor.nekosurf);
    expect(
      tester.widget<ThemeSwatch>(find.byType(ThemeSwatch).first).theme,
      ThemeColor.nekosurf,
    );
    // Holidays' colors aren't to choose: the app wears them by itself.
    expect(
      find.byType(ThemeSwatch),
      findsNWidgets(ThemeColor.values.where((t) => !t.isHoliday).length),
    );

    await tester.tap(
      find.byWidgetPredicate(
        (widget) => widget is ThemeSwatch && widget.theme == ThemeColor.cyan,
      ),
    );
    await tester.pump();
    expect(find.text('Cyan'), findsOneWidget);

    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(settings.appearance.value, Appearance.dark);
    expect(find.text('Dark'), findsOneWidget);

    await tester.tap(
      find.byWidgetPredicate(
        (widget) => widget is ThemeSwatch && widget.theme == ThemeColor.red,
      ),
    );
    await tester.pump();
    expect(settings.themeColor.value, ThemeColor.red);
    expect(find.text('Red'), findsOneWidget);
    expect(find.text('Cyan'), findsNothing);
  });

  testWidgets('OLED says it is always dark', (tester) async {
    await pumpSettings(tester);

    await tester.tap(
      find.byWidgetPredicate(
        (widget) => widget is ThemeSwatch && widget.theme == ThemeColor.oled,
      ),
    );
    await tester.pump();
    expect(settings.themeColor.value, ThemeColor.oled);
    expect(find.text('OLED'), findsOneWidget);
    expect(find.text('OLED is always dark'), findsOneWidget);

    // Nothing to choose: it's dark either way.
    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();
    expect(find.text('Light'), findsNothing);
  });

  testWidgets('NekoSurf says it is always dark too', (tester) async {
    await pumpSettings(tester);
    await settings.themeColor.set(ThemeColor.red);
    await tester.pump();

    await tester.tap(
      find.byWidgetPredicate(
        (widget) =>
            widget is ThemeSwatch && widget.theme == ThemeColor.nekosurf,
      ),
    );
    await tester.pump();
    expect(settings.themeColor.value, ThemeColor.nekosurf);
    // The app's name is in Settings too: this is the Color row's.
    expect(
      find.descendant(
        of: find.widgetWithText(SettingsRow, 'Color'),
        matching: find.text('NekoSurf'),
      ),
      findsOneWidget,
    );
    expect(find.text('NekoSurf is always dark'), findsOneWidget);
  });

  testWidgets('on a holiday in its colors, NekoSurf goes by the appearance', (
    tester,
  ) async {
    Holiday.clock = () => DateTime(2026, 12, 24);
    await pumpSettings(tester);
    expect(find.text('NekoSurf is always dark'), findsNothing);

    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Light'));
    await tester.pumpAndSettle();
    expect(settings.appearance.value, Appearance.light);

    // Without them, it's dark again.
    await settings.holidayColors.set(false);
    await tester.pump();
    expect(find.text('NekoSurf is always dark'), findsOneWidget);
  });

  testWidgets("4chan's styles say they are always light", (tester) async {
    await pumpSettings(tester);

    await tester.tap(
      find.byWidgetPredicate(
        (widget) =>
            widget is ThemeSwatch && widget.theme == ThemeColor.yotsubaB,
      ),
    );
    await tester.pump();
    expect(settings.themeColor.value, ThemeColor.yotsubaB);
    expect(find.text('Yotsuba B'), findsOneWidget);
    expect(find.text('Yotsuba B is always light'), findsOneWidget);
    expect(find.text('Light'), findsOneWidget);
  });

  testWidgets('the NSFW choices can be changed once NSFW boards are allowed', (
    tester,
  ) async {
    await pumpSettings(tester);
    final Finder eachTime = find.descendant(
      of: find.ancestor(
        of: find.text('Turn on each time'),
        matching: find.byType(SettingsRow),
      ),
      matching: find.byType(SettingsSwitch),
    );
    await tester.tap(eachTime, warnIfMissed: false);
    await tester.pump();
    expect(settings.nsfwEachSession.value, isFalse);

    await settings.allowNSFW.set(true);
    await tester.pumpAndSettle();
    await tester.tap(eachTime);
    await tester.pump();
    expect(settings.nsfwEachSession.value, isTrue);
  });

  testWidgets('caches clear without asking', (tester) async {
    await pumpSettings(tester);

    await tester.tap(find.text('Clear cache'));
    await tester.pump();
    expect(find.text('Cancel'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });
}
