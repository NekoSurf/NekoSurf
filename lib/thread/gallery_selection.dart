import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_chan/chan/file_server_limit.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/saved/download_folder.dart';
import 'package:flutter_chan/saved/downloads.dart';
import 'package:flutter_chan/saved/give_media.dart';
import 'package:flutter_chan/saved/media_batch.dart';
import 'package:flutter_chan/saved/photos_prompt.dart';
import 'package:flutter_chan/saved/photos_record.dart';
import 'package:flutter_chan/saved/post_media_actions.dart';
import 'package:flutter_chan/saved/report_failure.dart';
import 'package:flutter_chan/saved/saved_attachments_model.dart';
import 'package:flutter_chan/saved/saved_folders.dart';
import 'package:flutter_chan/saved/saved_lists_ui.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/ui/dash_header.dart';
import 'package:flutter_chan/ui/dash_menu.dart';
import 'package:flutter_chan/ui/haptics.dart';
import 'package:flutter_chan/ui/toast.dart';
import 'package:provider/provider.dart';

/// The files picked in a gallery, to save or share at once, and how far along
/// that is. Works like picking files in the Saved tab.
class GallerySelection extends ChangeNotifier {
  GallerySelection() {
    batch.addListener(notifyListeners);
    FileServerLimit.instance.addListener(_limitChanged);
  }

  final MediaBatch batch = MediaBatch();

  bool _selecting = false;
  final Set<String> _selected = <String>{};
  bool _disposed = false;

  bool get selecting => _selecting;
  int get count => _selected.length;

  bool contains(Post post) => _selected.contains(post.uploadId);

  void _limitChanged() {
    if (batch.isRunning) {
      notifyListeners();
    }
  }

  void start() {
    _selecting = true;
    notifyListeners();
  }

  /// Holding a file starts picking, with it.
  void hold(Post post) {
    if (!_selecting) {
      HapticFeedback.selectionClick();
      _selected.add(post.uploadId);
      start();
    }
  }

  void end() {
    _selecting = false;
    _selected.clear();
    notifyListeners();
  }

  void toggle(Post post) {
    if (!_selected.remove(post.uploadId)) {
      _selected.add(post.uploadId);
    }
    notifyListeners();
  }

  /// Picks [posts], and nothing else.
  void pick(Iterable<Post> posts) {
    _selected
      ..clear()
      ..addAll(posts.map((Post post) => post.uploadId));
    notifyListeners();
  }

  /// What went well is no longer picked, so what's left can be tried again;
  /// with nothing left, picking ends.
  void _finished(BatchResult result) {
    if (_disposed) {
      return;
    }
    _selected.removeAll(result.done);
    if (result.failed == 0 && !result.stopped) {
      _selecting = false;
      _selected.clear();
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    FileServerLimit.instance.removeListener(_limitChanged);
    batch.dispose();
    super.dispose();
  }

  /// The page's title while picking.
  String get title =>
      batch.isRunning ? '${batch.doneCount} of ${batch.total}' : '$count';

  String get subtitle => !batch.isRunning
      ? 'selected'
      : FileServerLimit.instance.limited
      ? 'Waiting for 4chan…'
      : 'done';

  /// The page's buttons while picking, for the picked ones of [files]; Select
  /// all picks [shown]. [threadFolder] is as for the viewer.
  List<Widget> actions(
    BuildContext context, {
    required List<Post> files,
    required List<Post> shown,
    String? Function(Post post)? threadFolder,
  }) {
    if (batch.isRunning) {
      return [
        DashIconButton(
          label: 'Stop',
          icon: const Icon(CupertinoIcons.stop_fill),
          onPressed: batch.stop,
        ),
      ];
    }
    final List<Post> picked = files.where(contains).toList();
    // The app's, so what it says shows even once the gallery has closed.
    final BuildContext app = Navigator.of(context, rootNavigator: true).context;
    Widget button(
      String label,
      IconData icon,
      void Function(BuildContext button) onPressed,
    ) => Builder(
      builder: (BuildContext button) => DashIconButton(
        label: label,
        icon: Icon(icon),
        onPressed: picked.isEmpty ? null : () => onPressed(button),
      ),
    );
    return [
      button(
        'Save',
        CupertinoIcons.add_circled,
        (BuildContext button) => _save(app, button, picked),
      ),
      button(
        'Save to Photos',
        CupertinoIcons.arrow_down_to_line,
        (_) => _saveToPhotos(app, picked, threadFolder),
      ),
      button(
        'Share',
        CupertinoIcons.share,
        (BuildContext button) => _share(app, button, picked),
      ),
      DashMenuButton(
        menuChildren: [
          DashMenuEntry(
            title: 'Select all',
            icon: CupertinoIcons.checkmark_circle_fill,
            onPressed: () => pick(shown),
          ),
          DashMenuEntry(
            title: 'Deselect all',
            icon: CupertinoIcons.circle,
            onPressed: () => pick(const <Post>[]),
          ),
        ],
      ),
      DashIconButton(
        label: 'Stop selecting',
        icon: const Icon(CupertinoIcons.xmark),
        onPressed: end,
      ),
    ];
  }

  /// Says how [result] went, for files that are [done] now, like "Saved 3".
  void _say(BuildContext app, BatchResult result, String done) {
    final int all = result.done.length + result.failed;
    showToast(
      app,
      result.stopped
          ? 'Stopped. $done'
          : result.failed > 0
          ? '${result.failed} of $all failed'
          : done,
    );
  }

  /// What saving or sharing calls each of [posts]' files, by upload.
  static Map<String, String> _namesOf(BuildContext app, List<Post> posts) =>
      <String, String>{
        for (final Post post in posts) post.uploadId: givenNameOf(app, post),
      };

  Future<void> _save(BuildContext app, BuildContext button, List<Post> posts) {
    final SavedAttachmentsProvider saved = app.read<SavedAttachmentsProvider>();
    final Map<String, String> names = _namesOf(app, posts);
    return saveToList(
      app,
      button,
      count: posts.length,
      ask: app.read<SettingsProvider>().askListOnSave.value,
      save: () async {
        if (batch.isRunning) {
          return const <String>{};
        }
        keepFeedback();
        Set<String> done = const <String>{};
        await reportingFailure(app, () async {
          // Asks for access once, not for each.
          await openSavedFolders();
          final BatchResult result = await batch.run(posts, (
            Post post,
            SaveProgress onProgress,
          ) async {
            await saved.save(
              post,
              fileName: names[post.uploadId]!,
              patient: true,
              onProgress: onProgress,
            );
            // Being saved from elsewhere already, it may have failed there.
            if (!saved.contains(post.uploadId)) {
              throw Exception('not saved');
            }
          });
          done = result.done;
          _finished(result);
          if (app.mounted) {
            _say(app, result, 'Saved ${done.length}');
          }
        }, message: "Couldn't save them");
        return done;
      },
    );
  }

  Future<void> _saveToPhotos(
    BuildContext app,
    List<Post> picked,
    String? Function(Post post)? threadFolder,
  ) async {
    final PhotosRecord? record = app.read<PhotosRecord?>();
    final SettingsProvider settings = app.read<SettingsProvider>();
    final Map<String, String> names = _namesOf(app, picked);
    List<Post> posts = picked;
    final List<Post> fresh = [
      for (final Post post in picked)
        if (!(record?.contains(post.uploadId) ?? false)) post,
    ];
    if (fresh.length < picked.length) {
      switch (await askSavingAgain(
        app,
        count: picked.length,
        savedBefore: picked.length - fresh.length,
      )) {
        case null:
          return;
        case SavingAgain.onlyNew:
          posts = fresh;
        case SavingAgain.all:
      }
    } else if (!await confirmSavingToPhotos(app, count: picked.length)) {
      return;
    }
    if (!app.mounted || batch.isRunning) {
      return;
    }
    keepFeedback();
    await reportingFailure(app, () async {
      await askForPhotos(PhotosPlace.of(settings));
      final BatchResult result = await batch.run(posts, (
        Post post,
        SaveProgress onProgress,
      ) async {
        await downloadToPhotos(
          post.fileUrl,
          names[post.uploadId]!,
          place: PhotosPlace.of(
            settings,
            threadFolder: threadFolder?.call(post),
          ),
          onProgress: onProgress,
          ask: false,
          patient: true,
        );
        await record?.add(<String>[post.uploadId]);
      });
      _finished(result);
      if (app.mounted) {
        _say(app, result, 'Saved ${result.done.length} to Photos');
      }
    });
  }

  Future<void> _share(
    BuildContext app,
    BuildContext button,
    List<Post> posts,
  ) async {
    final Map<String, String> names = _namesOf(app, posts);
    await reportingFailure(
      app,
      () => shareDownloads((Directory folder) async {
        final Map<String, File> files = <String, File>{};
        final BatchResult result = await batch.run(posts, (
          Post post,
          SaveProgress onProgress,
        ) async {
          // Each in a folder of its own: several can have the same name.
          files[post.uploadId] = await downloadToGive(
            await Directory('${folder.path}/${post.uploadId}').create(),
            post.fileUrl,
            names[post.uploadId]!,
            onProgress,
            patient: true,
          );
        });
        if (result.stopped) {
          return const <File>[];
        }
        if (result.failed > 0 && app.mounted) {
          _say(app, result, '');
        }
        return <File>[for (final Post post in posts) ?files[post.uploadId]];
      }, from: ShareAnchor(button)),
      message: "Couldn't share them",
    );
  }
}
