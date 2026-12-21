import 'package:flutter/material.dart';
import 'package:flutter_chan/chan/http_client.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/saved/saved_attachments_model.dart';
import 'package:flutter_chan/saved/saved_lists_model.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/thread/thread_gallery_page.dart';
import 'package:flutter_chan/ui/pills.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Post _media(int no, String ext) =>
    Post(board: 'g', no: no, time: 1700000000, tim: no, ext: ext);

void main() {
  Future<void> pumpGallery(WidgetTester tester, List<Post> posts) async {
    SharedPreferences.setMockInitialValues({});
    final SettingsProvider settings = SettingsProvider(
      await SharedPreferences.getInstance(),
    );
    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsProvider>.value(
        value: settings,
        child: MaterialApp(home: ThreadGalleryPage(mediaPosts: posts)),
      ),
    );
  }

  int tiles(WidgetTester tester) => find
      .byWidgetPredicate((widget) => widget.key is ValueKey<int>)
      .evaluate()
      .length;

  testWidgets('filters to images or videos', (tester) async {
    await pumpGallery(tester, [
      _media(1, '.jpg'),
      _media(2, '.webm'),
      _media(3, '.png'),
    ]);
    expect(tiles(tester), 3);

    await tester.tap(find.text('Images'));
    await tester.pumpAndSettle();
    expect(tiles(tester), 2);

    await tester.tap(find.text('Videos'));
    await tester.pumpAndSettle();
    expect(tiles(tester), 1);

    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    expect(tiles(tester), 3);
  });

  testWidgets('with only one kind there is nothing to filter', (tester) async {
    await pumpGallery(tester, [_media(1, '.jpg'), _media(2, '.png')]);
    expect(find.byType(MediaFilterPills), findsNothing);
  });

  testWidgets(
    'a picture opened from the gallery shows its post in the thread',
    (tester) async {
      http.runWithClient(
        () => httpClient,
        () => MockClient((_) async => http.Response('', 404)),
      );
      SharedPreferences.setMockInitialValues({});
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final List<int> shown = <int>[];
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<SettingsProvider>(
              create: (_) => SettingsProvider(prefs),
            ),
            ChangeNotifierProvider<SavedAttachmentsProvider>(
              create: (_) => SavedAttachmentsProvider(prefs),
            ),
            ChangeNotifierProvider<SavedListsProvider>(
              create: (_) => SavedListsProvider(prefs),
            ),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ThreadGalleryPage(
                      mediaPosts: [_media(1, '.jpg'), _media(2, '.png')],
                      onShowPost: shown.add,
                    ),
                  ),
                ),
                child: const Text('The thread'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('The thread'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey<int>(2)));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Show in thread'));
      await tester.pumpAndSettle();

      expect(shown, [2]);
      expect(find.byType(ThreadGalleryPage), findsNothing);
      expect(find.text('The thread'), findsOneWidget);
    },
  );
}
