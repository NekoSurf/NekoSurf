import 'package:flutter/material.dart';
import 'package:flutter_chan/chan/http_client.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/saved/photos_record.dart';
import 'package:flutter_chan/saved/saved_attachments_model.dart';
import 'package:flutter_chan/saved/saved_lists_model.dart';
import 'package:flutter_chan/settings/backup.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/thread/thread_media_viewer_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late SharedPreferences prefs;

  setUpAll(() {
    http.runWithClient(
      () => httpClient,
      () => MockClient((_) async => http.Response('', 404)),
    );
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  test('remembers what was saved to Photos, after a restart', () async {
    final PhotosRecord record = PhotosRecord(prefs);
    expect(record.contains('1700000000000'), isFalse);

    await record.add(<String>['1700000000000']);

    expect(record.contains('1700000000000'), isTrue);
    expect(PhotosRecord(prefs).contains('1700000000000'), isTrue);
    expect(PhotosRecord(prefs).contains('1700000000001'), isFalse);
  });

  test('forgets the oldest past its limit', () async {
    final PhotosRecord record = PhotosRecord(prefs);
    await record.add(<String>[
      for (int i = 0; i <= PhotosRecord.limit; i++) '$i',
    ]);

    expect(record.contains('0'), isFalse);
    expect(record.contains('1'), isTrue);
    expect(record.contains('${PhotosRecord.limit}'), isTrue);
  });

  test("is this phone's own, not backed up", () {
    expect(isLocalPreference(PhotosRecord.key), isTrue);
  });

  group('the viewer', () {
    Future<void> pumpViewer(WidgetTester tester, PhotosRecord record) async {
      final ValueNotifier<int?> current = ValueNotifier<int?>(1);
      addTearDown(current.dispose);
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
            ChangeNotifierProvider<PhotosRecord>.value(value: record),
          ],
          child: MaterialApp(
            home: ThreadMediaViewerPage(
              mediaPosts: [
                Post(board: 'g', no: 1, tim: 1700000000000, ext: '.jpg'),
              ],
              initialIndex: 0,
              currentPost: current,
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('offers Save to Photos for a file not saved there', (
      tester,
    ) async {
      await pumpViewer(tester, PhotosRecord(prefs));

      expect(find.bySemanticsLabel('Save to Photos'), findsOneWidget);
      expect(find.bySemanticsLabel('In Photos, save again'), findsNothing);
    });

    testWidgets('says a file is in Photos, and asks before saving again', (
      tester,
    ) async {
      final PhotosRecord record = PhotosRecord(prefs);
      await record.add(<String>['1700000000000']);
      await pumpViewer(tester, record);

      expect(find.bySemanticsLabel('In Photos, save again'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('In Photos, save again'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Already in Photos'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Already in Photos'), findsNothing);
    });
  });
}
