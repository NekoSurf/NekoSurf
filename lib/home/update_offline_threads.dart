import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_chan/offline/offline_threads.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:provider/provider.dart';

/// Whether the phone is on Wi-Fi or a cable, rather than mobile data.
Future<bool> onWifi() async {
  final List<ConnectivityResult> through = await Connectivity()
      .checkConnectivity();
  return through.contains(ConnectivityResult.wifi) ||
      through.contains(ConnectivityResult.ethernet);
}

/// Brings the threads saved for offline up to date in the background, as
/// [SettingsProvider.offlineUpdates] asks: a moment after launch, and
/// whenever the app is back at least [every] after the last time, on Wi-Fi
/// only unless it says mobile data too ([wifi] tells). Returns what stops
/// it.
VoidCallback updateOfflineThreadsOf(
  SettingsProvider settings, {
  OfflineThreads? offline,
  Duration after = const Duration(seconds: 5),
  Duration every = const Duration(minutes: 30),
  DateTime Function() now = DateTime.now,
  Future<bool> Function() wifi = onWifi,
}) {
  final OfflineThreads saved = offline ?? OfflineThreads.instance;
  DateTime? last;

  bool checking = false;

  Future<void> update() async {
    final OfflineUpdates when = settings.offlineUpdates.value;
    final DateTime? before = last;
    if (when == OfflineUpdates.off ||
        checking ||
        (before != null && now().difference(before) < every)) {
      return;
    }
    checking = true;
    try {
      if (when == OfflineUpdates.wifi && !await wifi()) {
        // Tried again when the app is back, maybe on Wi-Fi then.
        return;
      }
    } catch (e) {
      debugPrint('Could not tell how the phone is connected: $e');
      return;
    } finally {
      checking = false;
    }
    last = now();
    unawaited(saved.updateAll(inBackground: true));
  }

  // Not right at launch, while what's on screen first loads.
  final Timer first = Timer(after, () => unawaited(update()));
  final AppLifecycleListener lifecycle = AppLifecycleListener(
    onResume: () => unawaited(update()),
  );
  return () {
    first.cancel();
    lifecycle.dispose();
  };
}

/// Updates the threads saved for offline as [updateOfflineThreadsOf] says,
/// for as long as [child] is there.
class UpdateOfflineThreads extends StatefulWidget {
  const UpdateOfflineThreads({super.key, required this.child});

  final Widget child;

  @override
  State<UpdateOfflineThreads> createState() => _UpdateOfflineThreadsState();
}

class _UpdateOfflineThreadsState extends State<UpdateOfflineThreads> {
  late final VoidCallback _stop;

  @override
  void initState() {
    super.initState();
    _stop = updateOfflineThreadsOf(context.read<SettingsProvider>());
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
