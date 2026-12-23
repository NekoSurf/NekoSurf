import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_chan/chan/http_client.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/saved/downloads.dart';
import 'package:flutter_chan/saved/photos_record.dart';
import 'package:flutter_chan/saved/saved_attachments_model.dart';
import 'package:flutter_chan/saved/saved_lists_model.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/thread/thread_gallery_page.dart';
import 'package:flutter_chan/thread/thread_media_viewer_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Saves nothing, but says it did, once let to.
class _FakeSaved extends SavedAttachmentsProvider {
  _FakeSaved(super.prefs);

  final Set<String> ids = <String>{};
  final Set<String> failing = <String>{};
  Completer<void>? hold;

  @override
  bool contains(String id) => ids.contains(id);

  @override
  Future<void> save(
    Post post, {
    required String fileName,
    SaveProgress? onProgress,
    bool patient = false,
  }) async {
    expect(patient, isTrue);
    await hold?.future;
    if (failing.contains(post.uploadId)) {
      throw Exception('failed');
    }
    ids.add(post.uploadId);
  }
}

Post _media(int no, String ext) =>
    Post(board: 'g', no: no, tim: 100 + no, ext: ext, filename: 'file');

void main() {
  late Directory dir;
  late SharedPreferences prefs;
  late _FakeSaved saved;
  late PhotosRecord record;

  setUpAll(() {
    http.runWithClient(
      () => httpClient,
      () => MockClient((_) async => http.Response('', 404)),
    );
  });

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('gallery_selection_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => dir.path,
        );
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    saved = _FakeSaved(prefs);
    record = PhotosRecord(prefs);
  });

  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> pumpGallery(WidgetTester tester) async {
    final SettingsProvider settings = SettingsProvider(prefs);
    await settings.askListOnSave.set(false);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsProvider>.value(value: settings),
          ChangeNotifierProvider<SavedAttachmentsProvider>.value(value: saved),
          ChangeNotifierProvider<SavedListsProvider>(
            create: (_) => SavedListsProvider(prefs),
          ),
          ChangeNotifierProvider<PhotosRecord>.value(value: record),
        ],
        child: MaterialApp(
          home: ThreadGalleryPage(
            mediaPosts: [
              _media(1, '.jpg'),
              _media(2, '.webm'),
              _media(3, '.png'),
            ],
          ),
        ),
      ),
    );
  }

  Finder tile(int no) => find.byKey(ValueKey<int>(no));

  Future<void> waitFor(WidgetTester tester, bool Function() done) async {
    for (int i = 0; i < 100 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(done(), isTrue);
  }

  // It fades in, stays a moment and fades out, each timed from the last.
  Future<void> toastGone(WidgetTester tester) async {
    for (int i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 2));
    }
  }

  testWidgets('holding a file starts picking, and tapping picks more', (
    tester,
  ) async {
    await pumpGallery(tester);
    await tester.longPress(tile(1));
    await tester.pumpAndSettle();
    expect(find.text('1'), findsWidgets);
    expect(find.text('selected'), findsOneWidget);

    await tester.tap(tile(3));
    await tester.pumpAndSettle();
    expect(find.byType(ThreadMediaViewerPage), findsNothing);
    expect(
      tester
          .widgetList<GalleryTile>(find.byType(GalleryTile))
          .where((t) => t.selection.contains(t.post))
          .map((t) => t.post.no),
      [1, 3],
    );

    await tester.tap(find.bySemanticsLabel('Stop selecting'));
    await tester.pumpAndSettle();
    expect(find.text('Gallery'), findsOneWidget);
  });

  testWidgets('Select all picks only what is shown', (tester) async {
    await pumpGallery(tester);
    await tester.tap(find.text('Images'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Select'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select all'));
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel('Save'));
    await waitFor(tester, () => find.text('Saved 2').evaluate().isNotEmpty);
    expect(saved.ids, {'101', '103'});
    // All saved, picking is over.
    expect(find.text('Gallery'), findsOneWidget);
    await toastGone(tester);
  });

  testWidgets('what failed stays picked, to try again', (tester) async {
    saved.failing.add('102');
    await pumpGallery(tester);
    await tester.longPress(tile(1));
    await tester.pump();
    await tester.tap(tile(2));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Save'));
    await waitFor(
      tester,
      () => find.text('1 of 2 failed').evaluate().isNotEmpty,
    );
    expect(saved.ids, {'101'});
    expect(find.text('selected'), findsOneWidget);

    await toastGone(tester);
    saved.failing.clear();
    await tester.tap(find.bySemanticsLabel('Save'));
    await waitFor(tester, () => find.text('Saved 1').evaluate().isNotEmpty);
    expect(saved.ids, {'101', '102'});
    await toastGone(tester);
  });

  testWidgets('a save can be stopped, and goes on once the page is left', (
    tester,
  ) async {
    saved.hold = Completer<void>();
    await pumpGallery(tester);
    await tester.longPress(tile(1));
    await tester.pump();
    await tester.tap(tile(2));
    await tester.tap(tile(3));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Save'));
    await waitFor(tester, () => find.text('0 of 3').evaluate().isNotEmpty);

    await tester.tap(find.bySemanticsLabel('Stop'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Stopped. Saved 0'), findsOneWidget);
    expect(find.text('selected'), findsOneWidget);
    await toastGone(tester);

    saved.hold!.complete();
    saved.hold = Completer<void>();
    await tester.pump();
    saved.ids.clear();
    await tester.tap(find.bySemanticsLabel('Save'));
    await waitFor(tester, () => find.text('0 of 3').evaluate().isNotEmpty);
    tester
        .state<NavigatorState>(find.byType(Navigator))
        .pushReplacement(
          MaterialPageRoute<void>(builder: (_) => const Text('Elsewhere')),
        );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(ThreadGalleryPage), findsNothing);

    saved.hold!.complete();
    await waitFor(tester, () => find.text('Saved 3').evaluate().isNotEmpty);
    expect(saved.ids, {'101', '102', '103'});
    await toastGone(tester);
  });

  testWidgets('asks about files that are in Photos already', (tester) async {
    await record.add(<String>['101']);
    await pumpGallery(tester);
    await tester.longPress(tile(1));
    await tester.pump();
    await tester.tap(tile(2));
    await tester.tap(tile(3));
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel('Save to Photos'));
    await tester.pumpAndSettle();
    expect(find.text('1 of 3 already in Photos'), findsOneWidget);
    expect(find.text('Save 2 new'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('selected'), findsOneWidget);
  });
}
