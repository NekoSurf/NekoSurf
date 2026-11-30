import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter_chan/saved/saved_attachment.dart';
import 'package:flutter_chan/saved/saved_browsing.dart';
import 'package:flutter_chan/saved/saved_folders.dart';
import 'package:flutter_chan/saved/saved_lists_model.dart';
import 'package:flutter_chan/saved/saved_lists_ui.dart';
import 'package:flutter_chan/settings/backup.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/settings/synced_items.dart';
import 'package:flutter_chan/sync/sync_items.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;
  int clock = 1000;

  Future<SavedListsProvider> provider([Map<String, Object>? values]) async {
    SharedPreferences.setMockInitialValues(values ?? <String, Object>{});
    prefs = await SharedPreferences.getInstance();
    return SavedListsProvider(
      prefs,
      now: () => DateTime.fromMillisecondsSinceEpoch(clock++),
    );
  }

  SavedAttachment saved(String id, {bool video = false}) => SavedAttachment(
    type: video ? SavedAttachmentType.video : SavedAttachmentType.image,
    fileName: '$id.${video ? 'webm' : 'png'}',
    thumbnail: video ? '$id.jpg' : '$id.png',
    id: id,
    addedAt: int.parse(id),
  );

  group('lists', () {
    test('are kept in the order they were made, after a restart', () async {
      final SavedListsProvider lists = await provider();
      final SavedList cats = await lists.create(' Cats ', members: {'1'});
      final SavedList dogs = await lists.create('Dogs');
      expect([for (final l in lists.lists) l.name], ['Cats', 'Dogs']);

      await lists.rename(dogs.id, 'Good dogs');
      await lists.add(dogs.id, ['2', '3']);
      await lists.remove(cats.id, ['1']);

      final SavedListsProvider again = SavedListsProvider(prefs);
      expect([for (final l in again.lists) l.name], ['Cats', 'Good dogs']);
      expect(again.byId(cats.id)!.members, isEmpty);
      expect(again.byId(dogs.id)!.members, {'2', '3'});
      expect([for (final l in again.listsOf('2')) l.name], ['Good dogs']);
    });

    test('deleting one keeps the others; files deleted leave all', () async {
      final SavedListsProvider lists = await provider();
      final SavedList cats = await lists.create('Cats', members: {'1', '2'});
      final SavedList dogs = await lists.create('Dogs', members: {'2', '3'});

      await lists.removeEverywhere(['2']);
      expect(lists.byId(cats.id)!.members, {'1'});
      expect(lists.byId(dogs.id)!.members, {'3'});

      await lists.delete(cats.id);
      expect([for (final l in lists.lists) l.name], ['Dogs']);
    });

    test('show only the files here, but keep those still coming', () {
      const SavedList list = SavedList(
        id: 'a',
        name: 'Cats',
        createdAt: 1,
        members: {'100', '999'},
      );
      final List<SavedAttachment> all = [saved('100'), saved('200')];
      expect([for (final a in SavedBrowsing.inList(all, list)) a.id], ['100']);
      expect(SavedBrowsing.inList(all, null), all);
      expect(list.members, contains('999'));
    });

    test('are shown with images or videos only, as chosen', () async {
      final SavedListsProvider lists = await provider();
      final SavedList list = await lists.create('Mix', members: {'1', '2'});
      final SavedBrowsing browsing = SavedBrowsing(SettingsProvider(prefs))
        ..setList(list.id);
      final List<SavedAttachment> all = [
        saved('1'),
        saved('2', video: true),
        saved('3'),
      ];
      expect(browsing.shownList(lists)?.id, list.id);
      expect(
        [
          for (final a in browsing.visible(
            all,
            list: browsing.shownList(lists),
          ))
            a.id,
        ],
        ['2', '1'],
      );

      await lists.delete(list.id);
      expect(browsing.shownList(lists), isNull);
    });
  });

  group('with iCloud sync', () {
    test('a list goes up as one record, with its files', () async {
      final SavedListsProvider lists = await provider();
      final SavedList list = await lists.create('Cats', members: {'1'});
      final SyncItem item = savedListSyncItem(list);
      expect(item.kind, SyncKind.savedList);
      expect(item.key, list.id);
      expect(item.data['members'], ['1']);
      expect(item.media, isNull);

      final List<SyncItem> stored = localSyncItems(
        prefs,
        const SavedFolders(media: '/m', thumbnails: '/t'),
      );
      expect(
        stored.where((i) => i.kind == SyncKind.savedList).map((i) => i.key),
        [list.id],
      );
    });

    test('takes lists made, changed and deleted elsewhere', () async {
      final SavedListsProvider lists = await provider();
      final SavedList mine = await lists.create('Mine');
      const SavedList theirs = SavedList(
        id: 'theirs',
        name: 'Theirs',
        createdAt: 1,
        members: {'5'},
      );

      await lists.applySync([
        SyncChange(
          id: syncId(SyncKind.savedList, theirs.id),
          kind: SyncKind.savedList,
          key: theirs.id,
          data: theirs.toJson(),
        ),
        SyncChange(
          id: syncId(SyncKind.savedList, mine.id),
          kind: SyncKind.savedList,
          key: mine.id,
          data: mine.copyWith(name: 'Renamed', members: {'7'}).toJson(),
        ),
      ]);
      expect([for (final l in lists.lists) l.name], ['Theirs', 'Renamed']);
      expect(lists.byId(mine.id)!.members, {'7'});

      await lists.applySync([
        SyncChange(
          id: syncId(SyncKind.savedList, theirs.id),
          kind: SyncKind.savedList,
          key: theirs.id,
          deleted: true,
        ),
      ]);
      expect([for (final l in lists.lists) l.name], ['Renamed']);
      expect(
        [for (final l in SavedListsProvider(prefs).lists) l.name],
        ['Renamed'],
      );
    });
  });

  group('restoring a backup', () {
    late Directory dir;

    setUp(() => dir = Directory.systemTemp.createTempSync('lists_backup'));
    tearDown(() => dir.deleteSync(recursive: true));

    SavedFolders foldersOf(String name) {
      final SavedFolders folders = SavedFolders(
        media: '${dir.path}/$name/media',
        thumbnails: '${dir.path}/$name/thumbs',
      );
      Directory(folders.media).createSync(recursive: true);
      Directory(folders.thumbnails).createSync(recursive: true);
      return folders;
    }

    test("keeps the lists made since, joined with the backup's", () async {
      const SavedList cats = SavedList(
        id: 'cats',
        name: 'Cats',
        createdAt: 1,
        members: {'1'},
      );
      final SharedPreferences backedUp = await () async {
        SharedPreferences.setMockInitialValues({
          SavedListsProvider.storageKey: storedSavedLists([cats]),
        });
        return SharedPreferences.getInstance();
      }();
      final File zip = await createBackupFile(backedUp, foldersOf('a'), dir);

      const SavedList newer = SavedList(
        id: 'newer',
        name: 'Newer',
        createdAt: 5,
        members: {'9'},
      );
      SharedPreferences.setMockInitialValues({
        SavedListsProvider.storageKey: storedSavedLists([
          cats.copyWith(members: {'2'}),
          newer,
        ]),
      });
      final SharedPreferences here = await SharedPreferences.getInstance();
      await restoreBackupFile(zip.path, here, foldersOf('b'), dir);

      final List<SavedList> restored = savedListsIn(
        here.getStringList(SavedListsProvider.storageKey),
      );
      expect([for (final l in restored) l.name], ['Cats', 'Newer']);
      expect(restored.first.members, {'1', '2'});
    });
  });

  group('in the Saved tab', () {
    Future<SavedListsProvider> pump(
      WidgetTester tester,
      Widget Function(BuildContext context) child,
    ) async {
      final SavedListsProvider lists = await provider();
      await tester.pumpWidget(
        ChangeNotifierProvider<SavedListsProvider>.value(
          value: lists,
          child: CupertinoApp(
            home: CupertinoPageScaffold(child: Builder(builder: child)),
          ),
        ),
      );
      return lists;
    }

    testWidgets('a list is chosen, renamed and deleted from its pill', (
      tester,
    ) async {
      String? chosen;
      late StateSetter setChosen;
      final SavedListsProvider lists = await pump(
        tester,
        (context) => StatefulBuilder(
          builder: (context, setState) {
            setChosen = setState;
            return Center(
              child: SavedListPills(
                chosen: chosen,
                here: const {'1', '2'},
                onChanged: (id) => setState(() => chosen = id),
              ),
            );
          },
        ),
      );
      final SavedList cats = (await tester.runAsync(
        () => lists.create('Cats', members: {'1', '3'}),
      ))!;
      setChosen(() {});
      await tester.pump();

      // Only what's here is counted.
      expect(find.text('Cats'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
      await tester.tap(find.text('Cats'));
      await tester.pump();
      expect(chosen, cats.id);

      await tester.longPress(find.text('Cats'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(CupertinoTextField), 'Kittens');
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      expect(lists.byId(cats.id)!.name, 'Kittens');

      await tester.longPress(find.text('Kittens'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete list'));
      await tester.pumpAndSettle();
      expect(find.text('The files in it stay in Saved.'), findsOneWidget);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(lists.lists, isEmpty);
      expect(chosen, isNull);
    });

    testWidgets('New list asks for a name and makes an empty list', (
      tester,
    ) async {
      SavedList? made;
      final SavedListsProvider lists = await pump(
        tester,
        (context) => Center(
          child: CupertinoButton(
            child: const Text('New list'),
            onPressed: () async => made = await createSavedList(context),
          ),
        ),
      );
      await tester.tap(find.text('New list'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(CupertinoTextField), 'Cats');
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
      expect(lists.lists.single.name, 'Cats');
      expect(lists.lists.single.members, isEmpty);
      expect(made?.id, lists.lists.single.id);

      await tester.tap(find.text('New list'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(lists.lists, hasLength(1));
    });

    testWidgets('Add to list adds to a new list, then takes them out', (
      tester,
    ) async {
      final SavedListsProvider lists = await pump(
        tester,
        (context) => Center(
          child: Builder(
            builder: (button) => CupertinoButton(
              child: const Text('Add'),
              onPressed: () => showAddToList(context, button, {'1', '2'}),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New list…'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(CupertinoTextField), 'Cats');
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
      expect(lists.lists.single.name, 'Cats');
      expect(lists.lists.single.members, {'1', '2'});
      expect(find.text('Added to Cats'), findsOneWidget);

      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cats'));
      await tester.pumpAndSettle();
      expect(lists.lists.single.members, isEmpty);
      expect(find.text('Removed from Cats'), findsOneWidget);
      // The toast goes by itself.
      await tester.pump(const Duration(seconds: 5));
    });
  });

  group('saving from a thread', () {
    Future<SavedListsProvider> pumpSave(
      WidgetTester tester,
      List<String> saves, {
      bool works = true,
      bool ask = true,
    }) async {
      final SavedListsProvider lists = await provider();
      await tester.pumpWidget(
        ChangeNotifierProvider<SavedListsProvider>.value(
          value: lists,
          child: CupertinoApp(
            home: CupertinoPageScaffold(
              child: Center(
                child: Builder(
                  builder: (button) => CupertinoButton(
                    child: const Text('Save'),
                    onPressed: () => saveToList(
                      button,
                      button,
                      id: '42',
                      ask: ask,
                      save: () async {
                        saves.add('42');
                        return works;
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      return lists;
    }

    testWidgets('with the setting off, saves at once', (tester) async {
      final List<String> saves = <String>[];
      final SavedListsProvider lists = await pumpSave(
        tester,
        saves,
        ask: false,
      );
      await tester.runAsync(() => lists.create('Cats'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(saves, ['42']);
      expect(find.text('Save to'), findsNothing);
    });

    testWidgets('without lists, offers Saved only or a new list', (
      tester,
    ) async {
      final List<String> saves = <String>[];
      await pumpSave(tester, saves);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Save to'), findsOneWidget);
      expect(find.text('New list…'), findsOneWidget);
      await tester.tap(find.text('Saved only'));
      await tester.pumpAndSettle();
      expect(saves, ['42']);
    });

    testWidgets('with lists, saves into the one picked, or Saved only', (
      tester,
    ) async {
      final List<String> saves = <String>[];
      final SavedListsProvider lists = await pumpSave(tester, saves);
      final SavedList cats = (await tester.runAsync(
        () => lists.create('Cats'),
      ))!;

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Save to'), findsOneWidget);
      await tester.tap(find.text('Cats'));
      await tester.pumpAndSettle();
      expect(saves, ['42']);
      expect(lists.byId(cats.id)!.members, {'42'});
      expect(find.text('Saved to Cats'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Saved only'));
      await tester.pumpAndSettle();
      expect(saves, ['42', '42']);
    });

    testWidgets('into a new list', (tester) async {
      final List<String> saves = <String>[];
      final SavedListsProvider lists = await pumpSave(tester, saves);
      await tester.runAsync(() => lists.create('Cats'));

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New list…'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(CupertinoTextField), 'Dogs');
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
      expect(saves, ['42']);
      expect(lists.lists.firstWhere((l) => l.name == 'Dogs').members, {'42'});
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets("a save that fails isn't put in the list", (tester) async {
      final List<String> saves = <String>[];
      final SavedListsProvider lists = await pumpSave(
        tester,
        saves,
        works: false,
      );
      final SavedList cats = (await tester.runAsync(
        () => lists.create('Cats'),
      ))!;

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cats'));
      await tester.pumpAndSettle();
      expect(saves, ['42']);
      expect(lists.byId(cats.id)!.members, isEmpty);
    });
  });

  test('a list stored as something else is skipped', () {
    expect(
      savedListsIn([
        'not json',
        jsonEncode({'id': 1}),
      ]),
      isEmpty,
    );
  });
}
