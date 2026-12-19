import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter_chan/chan/post.dart' show formatFileSize;
import 'package:flutter_chan/home/update_checker.dart';
import 'package:flutter_chan/home/update_download.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/dash_dialogs.dart';
import 'package:flutter_chan/ui/open_url.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The tag of the version that's been skipped: it isn't offered again, the
/// next one is.
const String skippedUpdateKey = 'updates.skipped';

Future<void> offerAppUpdate(
  BuildContext context, {
  @visibleForTesting
  Future<AppUpdate?> Function({bool betas}) check = checkForAppUpdate,
}) async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  final AppUpdate? found = await check(
    betas: prefs.getBool(SettingsProvider.betaUpdatesKey) ?? false,
  );
  final AppUpdate? update = found?.tag == prefs.getString(skippedUpdateKey)
      ? null
      : found;
  if (Platform.isAndroid) {
    unawaited(clearUpdates(except: update));
  }
  if (!context.mounted || update == null) {
    return;
  }
  void skip() => unawaited(prefs.setString(skippedUpdateKey, update.tag));
  await showDashDialog<void>(
    context: context,
    builder: (_) => update.apk == null
        ? _OpenUpdateDialog(update: update, onSkip: skip)
        : DownloadUpdateDialog(
            update: update,
            download: UpdateDownload.new,
            install: installUpdate,
            onSkip: skip,
          ),
  );
}

/// Which version [update] is and what it brings, with a link to the rest;
/// [note] below.
class _AboutUpdate extends StatelessWidget {
  const _AboutUpdate({required this.update, this.note});

  final AppUpdate update;
  final String? note;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'NekoSurf ${update.version}',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: DashColors.text(context),
          ),
        ),
        if (update.headline case final String headline) Text(headline),
        // The dialog stays, to choose after reading.
        Semantics(
          link: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => openUrl(update.notes.toString()),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                "What's new",
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: context.accent,
                ),
              ),
            ),
          ),
        ),
        if (note case final String note) Text(note),
      ],
    );
  }
}

/// Closes the dialog, and the version isn't offered again.
class _SkipAction extends StatelessWidget {
  const _SkipAction({required this.onSkip});

  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    return DashDialogAction(
      child: const Text('Skip this version'),
      onPressed: () {
        onSkip();
        Navigator.of(context).pop();
      },
    );
  }
}

/// Offers [update] where it's to be had: on TestFlight or its release.
class _OpenUpdateDialog extends StatelessWidget {
  const _OpenUpdateDialog({required this.update, required this.onSkip});

  final AppUpdate update;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    return DashDialog(
      title: const Text('Update available'),
      content: _AboutUpdate(
        update: update,
        note: Platform.isIOS
            ? 'With Automatic Updates on in TestFlight, it installs new '
                  'versions by itself.'
            : null,
      ),
      actions: [
        DashDialogAction(
          isDefaultAction: true,
          child: Text(Platform.isIOS ? 'Open TestFlight' : 'View release'),
          onPressed: () {
            Navigator.of(context).pop();
            openUrl(update.page.toString());
          },
        ),
        DashDialogAction(
          child: const Text('Later'),
          onPressed: () => Navigator.of(context).pop(),
        ),
        _SkipAction(onSkip: onSkip),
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
    required this.onSkip,
  });

  final AppUpdate update;
  final UpdateDownload Function(AppUpdate update) download;
  final Future<void> Function(File apk) install;
  final VoidCallback onSkip;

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
          : !ready && !_failed
          ? _AboutUpdate(
              update: widget.update,
              note: 'A download of ${formatFileSize(widget.update.apk!.size)}.',
            )
          : Text(
              ready
                  ? 'Android asks you to confirm. The first time, it may ask '
                        'you to allow NekoSurf to install apps. Your boards, '
                        'saves and settings stay.'
                  : 'Try again, or get it from its release on GitHub.',
            ),
      actions: [
        if (!downloading && !ready && !_failed) ...[
          DashDialogAction(
            isDefaultAction: true,
            onPressed: _update,
            child: const Text('Update'),
          ),
          DashDialogAction(
            child: const Text('Later'),
            onPressed: () => Navigator.of(context).pop(),
          ),
          _SkipAction(onSkip: widget.onSkip),
        ] else if (_failed)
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
        if (ready || _failed)
          DashDialogAction(
            isDefaultAction: true,
            onPressed: ready ? _install : _update,
            child: Text(ready ? 'Install' : 'Try again'),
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
