import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_chan/board/favorite_model.dart';
import 'package:flutter_chan/bookmarks/bookmarks_model.dart';
import 'package:flutter_chan/chan/archives.dart';
import 'package:flutter_chan/history/history_model.dart';
import 'package:flutter_chan/history/watched_posts_model.dart';
import 'package:flutter_chan/home/app_shell.dart';
import 'package:flutter_chan/home/keep_thread_copies.dart';
import 'package:flutter_chan/home/routes.dart';
import 'package:flutter_chan/home/update_offline_threads.dart';
import 'package:flutter_chan/media/image_cache.dart';
import 'package:flutter_chan/media/load_again.dart';
import 'package:flutter_chan/media/video_players.dart';
import 'package:flutter_chan/media/video_server.dart';
import 'package:flutter_chan/offline/offline_threads.dart';
import 'package:flutter_chan/saved/downloads.dart';
import 'package:flutter_chan/saved/photos_record.dart';
import 'package:flutter_chan/saved/saved_attachments_model.dart';
import 'package:flutter_chan/saved/saved_folders.dart';
import 'package:flutter_chan/saved/saved_lists_model.dart';
import 'package:flutter_chan/settings/backup.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/settings/synced_items.dart';
import 'package:flutter_chan/sync/cloud_sync.dart';
import 'package:flutter_chan/ui/app_restart.dart';
import 'package:flutter_chan/ui/back_swipe_route.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/holiday_fall.dart';
import 'package:flutter_chan/ui/holidays.dart';
import 'package:flutter_chan/ui/keys.dart';
import 'package:flutter_chan/ui/open.dart';
import 'package:flutter_chan/ui/unfocus_on_push.dart';
import 'package:media_kit/media_kit.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visibility_detector/visibility_detector.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  VisibilityDetectorController.instance.updateInterval = const Duration(
    milliseconds: 16,
  );
  // Errors from async code outside the framework go the same way as the
  // framework's own (FlutterError.onError, which prints them), so there's
  // one place to hook in logging.
  WidgetsBinding.instance.platformDispatcher.onError = (error, stack) {
    FlutterError.reportError(
      FlutterErrorDetails(exception: error, stack: stack, library: 'NekoSurf'),
    );
    return true;
  };
  // Loaded before the first frame, so it shows the saved settings,
  // favorites and bookmarks rather than defaults.
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  CloudSync.instance.storedItems = storedSyncItems;
  unawaited(CloudSync.instance.load(prefs));
  // Before anything looks for them.
  await finishMovingSavedFiles(prefs);
  final SettingsProvider settings = SettingsProvider(prefs);
  // What didn't load tries again once the phone has a connection.
  LoadAgain.connected = Connectivity().onConnectivityChanged.where(
    (List<ConnectivityResult> through) =>
        through.any((result) => result != ConnectivityResult.none),
  );
  // Beyond this, the least recently watched videos are deleted.
  unawaited(VideoServer.instance.setMaxCacheBytes(300 * megabyte));
  unawaited(deleteSaveLeftovers());
  unawaited(deleteOldImageCache());
  unawaited(OfflineThreads.instance.load());
  unawaited(rememberArchiveBoards(prefs));
  runApp(AppRoot(prefs: prefs, settings: settings));
}

/// The app, taken down and built again for a restored backup
/// ([AppRestart]). What iCloud sync has to send goes when it's left, and
/// what changed elsewhere is fetched when it's back.
class AppRoot extends StatefulWidget {
  const AppRoot({super.key, required this.prefs, required this.settings});

  final SharedPreferences prefs;
  final SettingsProvider settings;

  @override
  State<AppRoot> createState() => _AppRootState();
}

class _AppRootState extends State<AppRoot> {
  late SettingsProvider _settings = widget.settings;
  Key _app = UniqueKey();
  bool _down = false;
  Object? _failure;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onHide: () => unawaited(CloudSync.instance.flush()),
      onResume: () => unawaited(CloudSync.instance.fetchQuietly()),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _restart(Future<void> Function() work) async {
    setState(() => _down = true);
    // The app is gone after this frame, and what it had loaded has written
    // what it still had to: none of that can land on top of [work]'s.
    await WidgetsBinding.instance.endOfFrame;
    Object? failure;
    try {
      await work();
    } catch (e) {
      debugPrint('Restoring failed: $e');
      failure = e;
    }
    final SettingsProvider old = _settings;
    _settings = SettingsProvider(widget.prefs);
    old.dispose();
    if (!mounted) {
      return;
    }
    if (failure == null) {
      _comeBack();
    } else {
      setState(() => _failure = failure);
    }
  }

  void _comeBack() {
    setState(() {
      _down = false;
      _failure = null;
      _app = UniqueKey();
    });
  }

  @override
  Widget build(BuildContext context) {
    return AppRestart(
      prefs: widget.prefs,
      restart: _restart,
      child: _down
          ? _Restoring(failure: _failure, onDone: _comeBack)
          : MyApp(key: _app, prefs: widget.prefs, settings: _settings),
    );
  }
}

/// While a backup is restored, and what went wrong if it didn't work.
///
/// Plain widgets, not an app: an app's navigator would take the focus, and
/// the app's own navigator, coming back in the same frame, would find it in
/// a page that's half gone (UnfocusOnPushObserver).
class _Restoring extends StatelessWidget {
  const _Restoring({required this.failure, required this.onDone});

  final Object? failure;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final bool isDark =
        View.of(context).platformDispatcher.platformBrightness ==
        Brightness.dark;
    final Color text = isDark ? Colors.white : Colors.black;
    final Object? failure = this.failure;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: isDark ? Colors.black : Colors.white,
        child: DefaultTextStyle(
          style: TextStyle(
            color: text,
            fontSize: 15,
            decoration: TextDecoration.none,
          ),
          textAlign: TextAlign.center,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: failure == null
                    ? [
                        CupertinoActivityIndicator(radius: 14, color: text),
                        const SizedBox(height: 16),
                        const Text('Restoring your backup…'),
                      ]
                    : [
                        const Text(
                          "Couldn't restore the backup",
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          failure is NotABackup
                              ? '$failure'
                              : 'Nothing was changed. ($failure)',
                        ),
                        const SizedBox(height: 20),
                        GestureDetector(
                          onTap: onDone,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 28,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              color: text.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: const Text(
                              'OK',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                      ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class MyApp extends StatelessWidget {
  const MyApp({super.key, required this.prefs, required this.settings});

  final SharedPreferences prefs;
  final SettingsProvider settings;

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        // Not lazy: iCloud sync applies changes made elsewhere to all of
        // them, once they're all there.
        ChangeNotifierProvider<BookmarksProvider>(
          create: (_) => BookmarksProvider(prefs),
          lazy: false,
        ),
        ChangeNotifierProvider<FavoriteProvider>(
          create: (_) => FavoriteProvider(prefs),
          lazy: false,
        ),
        ChangeNotifierProvider<SettingsProvider>.value(value: settings),
        ChangeNotifierProvider<HistoryProvider>(
          create: (_) => HistoryProvider(prefs, settings),
          lazy: false,
        ),
        ChangeNotifierProvider<SavedAttachmentsProvider>(
          create: (_) => SavedAttachmentsProvider(prefs),
          lazy: false,
        ),
        ChangeNotifierProvider<PhotosRecord>(
          create: (_) => PhotosRecord(prefs),
        ),
        ChangeNotifierProvider<SavedListsProvider>(
          create: (_) => SavedListsProvider(prefs),
          lazy: false,
        ),
        ChangeNotifierProvider<WatchedPostsProvider>(
          create: (_) => WatchedPostsProvider(prefs),
          lazy: false,
        ),
        ChangeNotifierProvider<OfflineThreads>.value(
          value: OfflineThreads.instance,
        ),
      ],
      child: const KeepThreadCopies(
        child: UpdateOfflineThreads(child: AppWithTheme()),
      ),
    );
  }
}

class AppWithTheme extends StatefulWidget {
  const AppWithTheme({super.key, this.home = const AppShell()});

  /// The page the app opens on.
  final Widget home;

  @override
  State<AppWithTheme> createState() => _AppWithThemeState();
}

class _AppWithThemeState extends State<AppWithTheme>
    with WidgetsBindingObserver {
  // Stays with the app's one navigator; an observer can't watch two.
  final UnfocusOnPushObserver _unfocusOnPush = UnfocusOnPushObserver();

  late final AppLifecycleListener _lifecycle;

  Brightness _phoneBrightness =
      WidgetsBinding.instance.platformDispatcher.platformBrightness;

  /// The holiday it is today, if any, whether or not the app dresses up.
  Holiday? _holiday = Holiday.on(Holiday.clock());

  /// Looks again at midnight, for a holiday that starts or ends with it.
  Timer? _midnight;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lifecycle = AppLifecycleListener(onHide: _left, onResume: _back);
    _waitForMidnight();
  }

  @override
  void dispose() {
    _midnight?.cancel();
    _lifecycle.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// The app was left: history kept only while it's open is forgotten.
  /// (NSFW boards turned on with the flame stay on until it's closed.)
  void _left() {
    context.read<HistoryProvider>().forgetSession();
  }

  /// Back in the app, maybe days later: which holiday is it now?
  void _back() {
    _checkHoliday();
    _waitForMidnight();
  }

  void _checkHoliday() {
    final Holiday? today = Holiday.on(Holiday.clock());
    if (today != _holiday) {
      setState(() => _holiday = today);
    }
  }

  void _waitForMidnight() {
    _midnight?.cancel();
    final DateTime now = Holiday.clock();
    final DateTime next = DateTime(now.year, now.month, now.day + 1);
    // A second past, so the clock reads the new day.
    _midnight = Timer(next.difference(now) + const Duration(seconds: 1), () {
      _checkHoliday();
      _waitForMidnight();
    });
  }

  @override
  void didChangePlatformBrightness() {
    setState(() {
      _phoneBrightness =
          WidgetsBinding.instance.platformDispatcher.platformBrightness;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ThemeColor chosen = context.select<SettingsProvider, ThemeColor>(
      (s) => s.themeColor.value,
    );
    final HolidayChoice choice = context
        .select<SettingsProvider, HolidayChoice>((s) => s.holiday.value);
    final Holiday? holiday = choice.fixed ?? _holiday;
    final bool holidayColors = context.select<SettingsProvider, bool>(
      (s) => s.holidayColors.value,
    );
    final ThemeColor themeColor = wornTheme(
      chosen,
      holiday,
      holidayColors: holidayColors,
    );
    final Holiday? falling =
        context.select<SettingsProvider, bool>((s) => s.holidayFall.value)
        ? holiday
        : null;
    final Brightness brightness =
        themeColor.fixedBrightness ??
        context
            .select<SettingsProvider, Appearance>((s) => s.appearance.value)
            .brightness(_phoneBrightness);
    final bool isDark = brightness == Brightness.dark;
    // Covered in the app switcher, videos needn't play on there.
    VideoPlayers.instance.pausesWhileInactive = context
        .select<SettingsProvider, bool>((s) => s.coverInAppSwitcher.value);

    return DashTheme(
      color: themeColor,
      flat: context.select<SettingsProvider, bool>((s) => s.flatColors.value),
      // The app can be dark on a light phone: the status bar goes by the app.
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle(
          statusBarBrightness: brightness,
          statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
        ),
        child: BackSwipeAnywhere(
          enabled: context.select<SettingsProvider, bool>(
            (s) => s.swipeAnywhereToGoBack.value,
          ),
          child: _buildApp(brightness, themeColor, falling),
        ),
      ),
    );
  }

  Widget _buildApp(
    Brightness brightness,
    ThemeColor themeColor,
    Holiday? falling,
  ) {
    return CupertinoApp(
      debugShowCheckedModeBanner: false,
      onGenerateInitialRoutes: (_) => [homeRoute(widget.home)],
      onGenerateRoute: generateRoute,
      navigatorObservers: [_unfocusOnPush],
      // Beyond this, fixed-size cards and rows cut their text off.
      builder: (context, child) => DestinationPages(
        pageFor: destinationPage,
        besideList: context.select<SettingsProvider, bool>(
          (s) => s.threadsBesideList.value,
        ),
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.3,
          child: Theme(
            data: Theme.of(context).copyWith(
              // iOS's slide everywhere, Android included.
              pageTransitionsTheme: PageTransitionsTheme(
                builders: {
                  for (final platform in TargetPlatform.values)
                    platform: const CupertinoPageTransitionsBuilder(),
                },
              ),
            ),
            child: AppKeys(
              // A holiday's snow or leaves drift down over every page.
              child: falling == null
                  ? child!
                  : Stack(
                      fit: StackFit.expand,
                      children: [
                        child!,
                        HolidayFall(holiday: falling),
                      ],
                    ),
            ),
          ),
        ),
      ),
      // Text cursors and selection, and buttons without a color of their own.
      theme: CupertinoThemeData(
        brightness: brightness,
        primaryColor: brightness == Brightness.dark
            ? themeColor.accent
            : themeColor.ink,
        scaffoldBackgroundColor: themeColor.palette(brightness).page,
        barBackgroundColor: themeColor.palette(brightness).card,
      ),
      localizationsDelegates: const [
        DefaultCupertinoLocalizations.delegate,
        DefaultMaterialLocalizations.delegate,
        DefaultWidgetsLocalizations.delegate,
      ],
    );
  }
}
