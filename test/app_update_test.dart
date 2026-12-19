import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_chan/home/update_checker.dart';
import 'package:flutter_chan/home/update_download.dart';
import 'package:flutter_chan/home/update_prompt.dart';
import 'package:flutter_chan/settings/backup.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/settings/settings_widgets.dart';
import 'package:flutter_chan/settings/update_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A download that goes as the test says.
class _FakeDownload extends UpdateDownload {
  _FakeDownload(super.update) : super(client: MockClient((_) async => _none));

  static final http.Response _none = http.Response('', 500);

  final Completer<File> done = Completer<File>();
  late void Function(double progress) progress;
  bool cancelled = false;

  @override
  Future<File> run({void Function(double progress)? onProgress}) {
    progress = onProgress!;
    return done.future;
  }

  @override
  void cancel() => cancelled = true;
}

void main() {
  const List<int> body = <int>[1, 2, 3, 4];
  final AppUpdate update = AppUpdate(
    tag: 'v0.14.0+350',
    page: Uri.parse('https://github.com/release'),
    notes: Uri.parse('https://github.com/release'),
    headline: 'A gallery and better zooming',
    apk: UpdateApk(
      url: Uri.parse('https://github.com/app.apk'),
      size: body.length,
      sha256: '${sha256.convert(body)}',
    ),
  );

  test("a release's version and headline come from its tag and title", () {
    expect(update.version, '0.14.0 (350)');
    expect(
      releaseHeadline('NekoSurf 0.13.1 (342) - Answer - in your own words'),
      'Answer - in your own words',
    );
    expect(releaseHeadline('NekoSurf 0.13.1 (342)'), isNull);
    expect(
      releaseHeadline('NekoSurf 0.13.1 (344) beta - A gallery'),
      'A gallery',
    );
    expect(
      AppUpdate(
        tag: 'beta-v0.13.1+344',
        page: update.page,
        notes: update.notes,
      ).version,
      '0.13.1 (344) beta',
    );
    expect(releaseHeadline(null), isNull);
  });

  group('offering an update', () {
    final AppUpdate next = AppUpdate(
      tag: 'v0.14.0+351',
      page: update.page,
      notes: update.notes,
    );

    late bool askedForBetas;

    Future<void> launch(WidgetTester tester, AppUpdate found) async {
      await tester.pumpWidget(CupertinoApp(home: Container(key: UniqueKey())));
      unawaited(
        offerAppUpdate(
          tester.element(find.byType(Container).first),
          check: ({bool betas = false}) async {
            askedForBetas = betas;
            return found;
          },
        ),
      );
      await tester.pumpAndSettle();
    }

    for (final AppUpdate offered in [
      update,
      AppUpdate(
        tag: update.tag,
        page: update.page,
        notes: update.notes,
        headline: update.headline,
      ),
    ]) {
      final String kind = offered.apk == null ? 'opened' : 'downloaded';

      testWidgets('$kind, says what it brings', (tester) async {
        SharedPreferences.setMockInitialValues({});
        await launch(tester, offered);
        expect(find.text('NekoSurf 0.14.0 (350)'), findsOneWidget);
        expect(find.text('A gallery and better zooming'), findsOneWidget);
        expect(find.text("What's new"), findsOneWidget);
      });

      testWidgets('$kind, is skipped until the next one', (tester) async {
        SharedPreferences.setMockInitialValues({});
        await launch(tester, offered);
        await tester.tap(find.text('Skip this version'));
        await tester.pumpAndSettle();
        expect(find.text('Update available'), findsNothing);

        await launch(tester, offered);
        expect(find.text('Update available'), findsNothing);
        await launch(tester, next);
        expect(find.text('NekoSurf 0.14.0 (351)'), findsOneWidget);
      });

      testWidgets('$kind, comes back after Later', (tester) async {
        SharedPreferences.setMockInitialValues({});
        await launch(tester, offered);
        await tester.tap(find.text('Later'));
        await tester.pumpAndSettle();
        expect(find.text('Update available'), findsNothing);
        await launch(tester, offered);
        expect(find.text('Update available'), findsOneWidget);
      });
    }

    testWidgets('fits a phone held sideways', (tester) async {
      tester.view
        ..physicalSize = const Size(640, 360)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      await launch(tester, update);
      expect(tester.takeException(), isNull);
      expect(find.text('Skip this version').hitTestable(), findsOneWidget);
    });

    testWidgets('includes betas only once switched on', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await launch(tester, update);
      expect(askedForBetas, isFalse);

      final SettingsProvider settings = SettingsProvider(
        await SharedPreferences.getInstance(),
      );
      await tester.pumpWidget(
        ChangeNotifierProvider<SettingsProvider>.value(
          value: settings,
          child: const CupertinoApp(
            home: SingleChildScrollView(child: UpdateSettings()),
          ),
        ),
      );
      await tester.tap(find.byType(SettingsSwitch));
      await tester.pumpAndSettle();
      expect(settings.betaUpdates.value, isTrue);

      await launch(tester, update);
      expect(askedForBetas, isTrue);
    });

    test("what's chosen about updates isn't backed up", () {
      expect(isLocalPreference(skippedUpdateKey), isTrue);
      expect(isLocalPreference(SettingsProvider.betaUpdatesKey), isTrue);
    });
  });

  group('the newest release, with betas', () {
    Map<String, dynamic> release(
      String tag, {
      bool beta = false,
      bool draft = false,
      bool files = true,
    }) => {
      'tag_name': tag,
      'prerelease': beta,
      'draft': draft,
      'assets': [
        if (files)
          {
            'name': 'app-arm64-v8a-release.apk',
            'browser_download_url': 'https://github.com/app.apk',
            'size': 60,
            'digest': 'sha256:ab',
          },
      ],
    };

    String? newest(List<Map<String, dynamic>> releases) =>
        newestRelease(releases, '2342')?['tag_name'] as String?;

    final Map<String, dynamic> full = release('v0.13.1+342');
    final Map<String, dynamic> beta = release('beta-v0.13.1+344', beta: true);

    test('is the one with the highest version, whatever the order', () {
      final older = release('beta-v0.13.1+343', beta: true);
      expect(newest([full, beta, older]), 'beta-v0.13.1+344');
      expect(newest([older, beta, full]), 'beta-v0.13.1+344');
      expect(newest([beta, release('v0.13.1+345')]), 'v0.13.1+345');
      expect(newest([beta, release('v0.14.0+345')]), 'v0.14.0+345');
    });

    test('leaves out a beta until its APK is there, and drafts', () {
      expect(
        newest([
          release('beta-v0.13.1+346', beta: true, files: false),
          release('v0.13.1+347', draft: true),
          release('nightly'),
          full,
        ]),
        'v0.13.1+342',
      );
      expect(newest([]), isNull);
    });
  });

  group('the APK of a release', () {
    Map<String, dynamic> asset(String abi, {String? digest = 'sha256:AB'}) => {
      'name': 'app-$abi-release.apk',
      'browser_download_url': 'https://github.com/$abi.apk',
      'size': 60,
      'digest': digest,
    };

    test('is the one for the kind installed', () {
      final Map<String, dynamic> release = {
        'assets': [asset('arm64-v8a'), asset('armeabi-v7a'), asset('x86_64')],
      };
      expect(updateApkOf(release, '1342')?.url.path, '/armeabi-v7a.apk');
      expect(updateApkOf(release, '2342')?.url.path, '/arm64-v8a.apk');
      expect(updateApkOf(release, '4342')?.url.path, '/x86_64.apk');
      expect(updateApkOf(release, '2342')?.sha256, 'ab');
      // One APK for every phone, built by hand.
      expect(updateApkOf(release, '342'), isNull);
    });

    test('needs a checksum', () {
      expect(
        updateApkOf({
          'assets': [asset('arm64-v8a', digest: null)],
        }, '2342'),
        isNull,
      );
      expect(updateApkOf({}, '2342'), isNull);
    });
  });

  group('downloading', () {
    late Directory folder;
    late int asked;

    setUp(() {
      asked = 0;
      folder = Directory.systemTemp.createTempSync('app_update_test');
      addTearDown(() => folder.deleteSync(recursive: true));
    });

    UpdateDownload download(List<int> answer, {int status = 200}) =>
        UpdateDownload(
          update,
          folder: folder,
          client: MockClient((_) async {
            asked++;
            return http.Response.bytes(answer, status);
          }),
        );

    test('keeps the file, and finds it again', () async {
      final List<double> progress = <double>[];
      final File file = await download(body).run(onProgress: progress.add);
      expect(file.readAsBytesSync(), body);
      expect(progress.last, 1);
      expect((await download(body).run()).path, file.path);
      expect(asked, 1);
    });

    test("refuses a file that isn't the release's", () async {
      await expectLater(
        download(<int>[9, 9, 9, 9]).run(),
        throwsA(isA<UpdateDamaged>()),
      );
      expect(folder.listSync(), isEmpty);
    });

    test('fails on an error', () async {
      await expectLater(
        download(body, status: 404).run(),
        throwsA(isA<http.ClientException>()),
      );
      expect(folder.listSync(), isEmpty);
    });
  });

  group('the dialog', () {
    late List<_FakeDownload> downloads;
    late List<File> installed;

    Future<void> pump(WidgetTester tester) async {
      downloads = <_FakeDownload>[];
      installed = <File>[];
      await tester.pumpWidget(
        CupertinoApp(
          home: DownloadUpdateDialog(
            update: update,
            download: (update) {
              downloads.add(_FakeDownload(update));
              return downloads.last;
            },
            install: (apk) async => installed.add(apk),
            onSkip: () {},
          ),
        ),
      );
    }

    testWidgets('downloads, then opens the installer', (tester) async {
      await pump(tester);
      expect(downloads, isEmpty);
      await tester.tap(find.text('Update'));
      await tester.pump();
      downloads.single.progress(0.5);
      await tester.pump();
      expect(find.text('Downloading update'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);

      downloads.single.done.complete(File('a.apk'));
      await tester.pump();
      await tester.pump();
      expect(installed, hasLength(1));
      // Backed out of the installer, it can be opened again.
      await tester.tap(find.text('Install'));
      await tester.pump();
      expect(installed, hasLength(2));
    });

    testWidgets('closed, it stops the download', (tester) async {
      await pump(tester);
      await tester.tap(find.text('Update'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      expect(downloads.single.cancelled, isTrue);
      downloads.single.done.completeError(http.ClientException('closed'));
      await tester.pump();
      expect(installed, isEmpty);
    });

    testWidgets('failed, it offers to try again', (tester) async {
      await pump(tester);
      await tester.tap(find.text('Update'));
      await tester.pump();
      downloads.single.done.completeError(http.ClientException('offline'));
      await tester.pump();
      await tester.pump();
      expect(find.text('View release'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await tester.pump();
      expect(downloads, hasLength(2));
      expect(find.text('Downloading update'), findsOneWidget);
    });
  });
}
