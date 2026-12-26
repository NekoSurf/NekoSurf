import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_chan/chan/file_server_limit.dart';
import 'package:http/http.dart' show ClientException;

/// Says when to try again what didn't load for lack of a connection, for as
/// long as something listens: when the phone connects ([connected]), when
/// the app is back on screen, and when 4chan lets up ([FileServerLimit]).
/// None of these tells of a dead spot, or of a server that had trouble, so
/// also after [firstWait], then ever less often, at most every
/// [longestWait]. Never while the app isn't on screen.
class LoadAgain extends ChangeNotifier {
  @visibleForTesting
  LoadAgain({
    this.firstWait = const Duration(seconds: 3),
    this.longestWait = const Duration(seconds: 15),
  });

  static LoadAgain instance = LoadAgain();

  /// Tells when the phone connected to a network, or to another one; the app
  /// sets it on launch.
  static Stream<void>? connected;

  final Duration firstWait;
  final Duration longestWait;

  late Duration _wait = firstWait;
  Timer? _timer;
  StreamSubscription<void>? _connected;
  AppLifecycleListener? _lifecycle;

  /// Whether [error] may be gone the next time: the connection's fault, or a
  /// server that had trouble. Not a file that isn't there or can't be read.
  static bool helps(Object error) => switch (error) {
    FileServerStatus() => error.retryable,
    HttpExceptionWithStatus(:final int statusCode) =>
      statusCode == 429 || statusCode >= 500,
    IOException() => error is! FileSystemException,
    ClientException() || TimeoutException() => true,
    _ => false,
  };

  @override
  void addListener(VoidCallback listener) {
    final bool first = !hasListeners;
    super.addListener(listener);
    if (!first) {
      return;
    }
    _connected = connected?.listen((_) => now());
    _lifecycle = AppLifecycleListener(
      onHide: () => _timer?.cancel(),
      onShow: now,
    );
    FileServerLimit.instance.addListener(_limitChanged);
    _wait = firstWait;
    _arm();
  }

  @override
  void removeListener(VoidCallback listener) {
    final bool had = hasListeners;
    super.removeListener(listener);
    if (!had || hasListeners) {
      return;
    }
    unawaited(_connected?.cancel());
    _connected = null;
    _lifecycle?.dispose();
    _lifecycle = null;
    FileServerLimit.instance.removeListener(_limitChanged);
    _timer?.cancel();
  }

  void _limitChanged() {
    if (!FileServerLimit.instance.limited) {
      now();
    }
  }

  /// Something changed for the better: tries again right away.
  @visibleForTesting
  void now() {
    if (!hasListeners) {
      return;
    }
    _wait = firstWait;
    _arm();
    notifyListeners();
  }

  void _arm() {
    _timer?.cancel();
    _timer = Timer(_wait, () {
      _wait = Duration(
        microseconds: min(_wait.inMicroseconds * 2, longestWait.inMicroseconds),
      );
      _arm();
      notifyListeners();
    });
  }
}

/// An [Image] that loads by itself later when it couldn't for lack of a
/// connection ([LoadAgain]). Until it has, it goes on showing what
/// [errorBuilder] made of the failure.
class LoadAgainImage extends StatefulWidget {
  const LoadAgainImage({
    super.key,
    required this.image,
    this.fit,
    this.gaplessPlayback = false,
    this.frameBuilder,
    this.loadingBuilder,
    required this.errorBuilder,
  });

  final ImageProvider<Object> image;
  final BoxFit? fit;
  final bool gaplessPlayback;
  final ImageFrameBuilder? frameBuilder;
  final ImageLoadingBuilder? loadingBuilder;
  final ImageErrorWidgetBuilder errorBuilder;

  @override
  State<LoadAgainImage> createState() => _LoadAgainImageState();
}

class _LoadAgainImageState extends State<LoadAgainImage> {
  // What to listen to, kept: tests set their own.
  final LoadAgain _again = LoadAgain.instance;

  // Counts how often it has loaded after a failure: a new [Image] each time,
  // as one that failed doesn't look again.
  int _loaded = 0;
  bool _waiting = false;
  bool _trying = false;

  void _failed(Object error) {
    if (!_waiting && LoadAgain.helps(error)) {
      _waiting = true;
      _again.addListener(_try);
    }
  }

  void _stopWaiting() {
    if (_waiting) {
      _waiting = false;
      _again.removeListener(_try);
    }
  }

  Future<void> _try() async {
    if (_trying || !mounted) {
      return;
    }
    _trying = true;
    final ImageProvider<Object> image = widget.image;
    Object? failure;
    // Out of sight, so what shows doesn't flicker with every try.
    await precacheImage(image, context, onError: (e, _) => failure = e);
    _trying = false;
    if (!mounted || image != widget.image || !_waiting) {
      return;
    }
    if (failure case final Object error) {
      if (!LoadAgain.helps(error)) {
        _stopWaiting();
      }
      return;
    }
    _stopWaiting();
    setState(() => _loaded++);
  }

  @override
  void didUpdateWidget(LoadAgainImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image != widget.image) {
      _stopWaiting();
    }
  }

  @override
  void dispose() {
    _stopWaiting();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Image(
      key: ValueKey<String>('loaded $_loaded'),
      image: widget.image,
      fit: widget.fit,
      gaplessPlayback: widget.gaplessPlayback,
      frameBuilder: widget.frameBuilder,
      loadingBuilder: widget.loadingBuilder,
      errorBuilder: (context, error, stackTrace) {
        _failed(error);
        return widget.errorBuilder(context, error, stackTrace);
      },
    );
  }
}
