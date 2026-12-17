import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_chan/home/update_offline_threads.dart';
import 'package:flutter_chan/offline/offline_threads.dart';
import 'package:flutter_chan/offline/offline_threads_page.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Counts the updates asked for.
class _Counting extends OfflineThreads {
  _Counting() : super(() async => Directory.systemTemp);

  final List<bool> asked = <bool>[];

  @override
  Future<OfflineUpdateResult> updateAll({
    bool Function(OfflineThread thread)? where,
    bool inBackground = false,
  }) async {
    asked.add(inBackground);
    return (threads: 0, posts: 0, failed: 0);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SettingsProvider settings;
  late _Counting offline;
  late DateTime time;
  late bool wifi;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = SettingsProvider(await SharedPreferences.getInstance());
    offline = _Counting();
    time = DateTime(2026, 12, 17, 12);
    wifi = true;
  });

  void comeBack() => [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ].forEach(WidgetsBinding.instance.handleAppLifecycleStateChanged);

  VoidCallback start() => updateOfflineThreadsOf(
    settings,
    offline: offline,
    after: Duration.zero,
    every: const Duration(minutes: 30),
    now: () => time,
    wifi: () async => wifi,
  );

  // The checks of how the phone is connected are answered.
  Future<void> settle() => Future<void>.delayed(Duration.zero);

  test(
    'updates in the background after launch, and back after a while',
    () async {
      final VoidCallback stop = start();
      await settle();
      expect(offline.asked, [true]);

      time = time.add(const Duration(minutes: 10));
      comeBack();
      await settle();
      expect(offline.asked, hasLength(1));

      time = time.add(const Duration(minutes: 25));
      comeBack();
      await settle();
      expect(offline.asked, hasLength(2));
      stop();
    },
  );

  test('on Wi-Fi only, it waits for Wi-Fi', () async {
    wifi = false;
    final VoidCallback stop = start();
    await settle();
    expect(offline.asked, isEmpty);

    wifi = true;
    comeBack();
    await settle();
    expect(offline.asked, hasLength(1));
    stop();
  });

  test('on mobile data too, if asked', () async {
    settings.offlineUpdates.set(OfflineUpdates.always);
    wifi = false;
    final VoidCallback stop = start();
    await settle();
    expect(offline.asked, hasLength(1));
    stop();
  });

  test('not when turned off', () async {
    settings.offlineUpdates.set(OfflineUpdates.off);
    final VoidCallback stop = start();
    await settle();
    comeBack();
    await settle();
    expect(offline.asked, isEmpty);
    stop();
  });

  test('says what an update came to', () {
    expect(
      describeOfflineUpdate((threads: 0, posts: 0, failed: 0)),
      'No new posts',
    );
    expect(
      describeOfflineUpdate((threads: 1, posts: 1, failed: 0)),
      '1 new post in 1 thread',
    );
    expect(
      describeOfflineUpdate((threads: 2, posts: 12, failed: 1)),
      "12 new posts in 2 threads. 1 thread couldn't be updated.",
    );
    expect(
      describeOfflineUpdate((threads: 0, posts: 0, failed: 3)),
      "3 threads couldn't be updated.",
    );
  });
}
