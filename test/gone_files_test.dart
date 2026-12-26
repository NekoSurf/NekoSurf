import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_chan/saved/saved_attachments_model.dart';
import 'package:flutter_chan/saved/saved_folders.dart';
import 'package:flutter_chan/saved/saved_lists_model.dart';
import 'package:flutter_chan/saved/saved_tab.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/sync/cloud_sync.dart';
import 'package:flutter_chan/sync/sync_items.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const MethodChannel paths = MethodChannel('plugins.flutter.io/path_provider');
  const MethodChannel cloud = MethodChannel('nekosurf/cloudsync');

  late Directory dir;
  late SharedPreferences prefs;
  late SavedAttachmentsProvider saved;
  late SavedListsProvider lists;
  late List<String> deleted;
  late List<String> asked;
  late List<String> inICloud;

  TestDefaultBinaryMessenger messenger() =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('gone_files_test');
    deleted = <String>[];
    asked = <String>[];
    inICloud = <String>[];
    messenger().setMockMethodCallHandler(paths, (_) async => dir.path);
    messenger().setMockMethodCallHandler(cloud, (MethodCall call) async {
      switch (call.method) {
        case 'delete':
          deleted.addAll((call.arguments as List).cast());
        case 'download':
          asked.addAll((call.arguments as List).cast());
          return inICloud;
        case 'takeInbox':
          return <Object?>[];
        case 'status':
          return <String, Object?>{};
      }
      return null;
    });

    SharedPreferences.setMockInitialValues({
      'savedAttachments': [
        for (final String id in ['100', '200', '300'])
          jsonEncode({
            'savedAttachmentType': 'image',
            'fileName': '$id.png',
            'thumbnail': '$id.png',
            'id': id,
          }),
      ],
      'sync.iCloud': true,
      'sync.joined': true,
      'sync.checkedICloud': true,
    });
    prefs = await SharedPreferences.getInstance();
    final CloudSync sync = CloudSync.forTesting((_) async => <SyncItem>[]);
    await sync.load(prefs);
    lists = SavedListsProvider(prefs, sync: sync);
    await lists.create('Cats', members: {'100', '300'});
    saved = SavedAttachmentsProvider(
      prefs,
      sync: sync,
      syncFolders: () async => SavedFolders(
        media: dir.path,
        thumbnails: '${dir.path}/savedThumbnails',
      ),
    );
    // The other two were deleted in the Files app.
    File('${dir.path}/300.png').writeAsStringSync('x');
  });

  tearDown(() {
    messenger().setMockMethodCallHandler(paths, null);
    messenger().setMockMethodCallHandler(cloud, null);
    dir.deleteSync(recursive: true);
  });

  /// The Saved tab, on show or behind another tab.
  Future<void> pumpTab(WidgetTester tester, {bool shown = true}) =>
      tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<SettingsProvider>(
              create: (_) => SettingsProvider(prefs),
            ),
            ChangeNotifierProvider<SavedAttachmentsProvider>.value(
              value: saved,
            ),
            ChangeNotifierProvider<SavedListsProvider>.value(value: lists),
          ],
          child: MaterialApp(
            home: TickerMode(enabled: shown, child: const SavedTab()),
          ),
        ),
      );

  /// Lets real files be read, and draws what came of it.
  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  final Finder question = find.text('Delete 2 files everywhere?');

  testWidgets('files gone from this device go from the others only if asked '
      'to', (tester) async {
    await pumpTab(tester);
    await settle(tester);
    expect(question, findsOneWidget);
    expect(deleted, isEmpty);

    await tester.tap(find.text('Delete'));
    await settle(tester);
    expect(question, findsNothing);
    expect(saved.attachments.map((a) => a.id), ['300']);
    expect(deleted.toSet(), {
      syncId(SyncKind.saved, '100'),
      syncId(SyncKind.saved, '200'),
    });
    expect(lists.lists.single.members, {'300'});
  });

  testWidgets("they can come back, and it's said if iCloud lacks one", (
    tester,
  ) async {
    inICloud = [syncId(SyncKind.saved, '100')];
    await pumpTab(tester);
    await settle(tester);

    asked.clear();
    await tester.tap(find.text('Bring back'));
    await settle(tester);
    expect(asked, [
      syncId(SyncKind.saved, '100'),
      syncId(SyncKind.saved, '200'),
    ]);
    expect(find.text("iCloud doesn't have 1 of them"), findsOneWidget);
    expect(saved.attachments, hasLength(3));
    expect(deleted, isEmpty);
    // The message goes.
    for (int i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 2));
    }
  });

  testWidgets('dismissed, nothing happens to them, and the app asks again '
      "when it's back", (tester) async {
    await pumpTab(tester);
    await settle(tester);
    await tester.tapAt(const Offset(5, 5));
    await settle(tester);
    expect(question, findsNothing);
    expect(saved.attachments, hasLength(3));
    expect(deleted, isEmpty);

    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(question, findsOneWidget);
  });

  testWidgets('behind another tab, it waits till the Saved tab is on show', (
    tester,
  ) async {
    await pumpTab(tester, shown: false);
    await settle(tester);
    expect(question, findsNothing);

    await pumpTab(tester);
    await settle(tester);
    expect(question, findsOneWidget);
    expect(deleted, isEmpty);
  });
}
