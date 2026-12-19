import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter_chan/chan/post.dart' show formatFileSize;
import 'package:flutter_chan/home/update_checker.dart';
import 'package:flutter_chan/home/update_download.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/dash_dialogs.dart';
import 'package:flutter_chan/ui/open_url.dart';

Future<void> offerAppUpdate(BuildContext context) async {
  final AppUpdate? update = await checkForAppUpdate();
  if (Platform.isAndroid) {
    unawaited(clearUpdates(except: update));
  }
  if (!context.mounted || update == null) {
    return;
  }
  await showDashDialog<void>(
    context: context,
    builder: (_) => update.apk == null
        ? _OpenUpdateDialog(update: update)
        : DownloadUpdateDialog(
            update: update,
            download: UpdateDownload.new,
            install: installUpdate,
          ),
  );
}

/// Offers [update] where it's to be had: on TestFlight or its release.
class _OpenUpdateDialog extends StatelessWidget {
  const _OpenUpdateDialog({required this.update});

  final AppUpdate update;

  @override
  Widget build(BuildContext context) {
    return DashDialog(
      title: const Text('Update available'),
      content: Text(
        Platform.isIOS
            ? 'A newer version of NekoSurf is available on TestFlight. With '
                  'Automatic Updates on there, it installs new versions by '
                  'itself.'
            : 'A newer version of NekoSurf is available.',
      ),
      actions: [
        DashDialogAction(
          child: const Text('Later'),
          onPressed: () => Navigator.of(context).pop(),
        ),
        DashDialogAction(
          isDefaultAction: true,
          child: Text(Platform.isIOS ? 'Open TestFlight' : 'View release'),
          onPressed: () {
            Navigator.of(context).pop();
            openUrl(update.page.toString());
          },
        ),
      ],
    );
  }
}

/// Offers to download [update] and install it, on Android. Closing it stops
/// the download.
class DownloadUpdateDialog extends StatefulWidget {
  const DownloadUpdateDialog({
    super.key,
    required this.update,
    required this.download,
    required this.install,
  });

  final AppUpdate update;
  final UpdateDownload Function(AppUpdate update) download;
  final Future<void> Function(File apk) install;

  @override
  State<DownloadUpdateDialog> createState() => _DownloadUpdateDialogState();
}

class _DownloadUpdateDialogState extends State<DownloadUpdateDialog> {
  UpdateDownload? _download;
  double _progress = 0;

  /// Downloaded, and handed to Android's installer.
  File? _apk;
  bool _failed = false;

  @override
  void dispose() {
    _download?.cancel();
    super.dispose();
  }

  Future<void> _update() async {
    final UpdateDownload download = widget.download(widget.update);
    setState(() {
      _download = download;
      _progress = 0;
      _failed = false;
    });
    try {
      final File apk = await download.run(
        onProgress: (double progress) {
          // The bar moves a percent at a time.
          if (mounted && progress - _progress >= 0.01) {
            setState(() => _progress = progress);
          }
        },
      );
      if (!mounted) {
        return;
      }
      setState(() => _apk = apk);
      await _install();
    } catch (e) {
      debugPrint('Could not download the update: $e');
      if (mounted) {
        setState(() => _failed = true);
      }
    } finally {
      _download = null;
    }
  }

  Future<void> _install() async {
    try {
      await widget.install(_apk!);
    } catch (e) {
      debugPrint('Could not install the update: $e');
      if (mounted) {
        setState(() {
          _apk = null;
          _failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool ready = _apk != null;
    final bool downloading = _download != null && !ready && !_failed;
    return DashDialog(
      title: Text(
        downloading
            ? 'Downloading update'
            : ready
            ? 'Ready to install'
            : _failed
            ? "Couldn't update"
            : 'Update available',
      ),
      content: downloading
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Semantics(
                label: 'Downloading',
                value: '${(_progress * 100).round()}%',
                child: _ProgressBar(progress: _progress),
              ),
            )
          : Text(
              ready
                  ? 'Android asks you to confirm. The first time, it may ask '
                        'you to allow NekoSurf to install apps. Your boards, '
                        'saves and settings stay.'
                  : _failed
                  ? 'Try again, or get it from its release on GitHub.'
                  : 'A newer version of NekoSurf is available '
                        '(${formatFileSize(widget.update.apk!.size)}).',
            ),
      actions: [
        if (_failed)
          DashDialogAction(
            child: const Text('View release'),
            onPressed: () {
              Navigator.of(context).pop();
              openUrl(widget.update.page.toString());
            },
          )
        else
          DashDialogAction(
            child: Text(downloading ? 'Cancel' : 'Later'),
            onPressed: () => Navigator.of(context).pop(),
          ),
        if (!downloading)
          DashDialogAction(
            isDefaultAction: true,
            onPressed: ready ? _install : _update,
            child: Text(
              ready
                  ? 'Install'
                  : _failed
                  ? 'Try again'
                  : 'Update',
            ),
          ),
      ],
    );
  }
}

class _ProgressBar extends StatelessWidget {
  const _ProgressBar({required this.progress});

  final double progress;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        height: 8,
        width: double.infinity,
        child: ColoredBox(
          color: DashColors.border(context),
          child: FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: progress.clamp(0, 1),
            child: ColoredBox(color: context.accent),
          ),
        ),
      ),
    );
  }
}
