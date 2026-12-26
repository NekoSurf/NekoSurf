import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter_chan/media/frame_search.dart';
import 'package:flutter_chan/media/media_video.dart';
import 'package:flutter_chan/media/reverse_image_search.dart';
import 'package:flutter_chan/media/shared_media_viewer.dart';
import 'package:flutter_chan/saved/download_folder.dart';
import 'package:flutter_chan/saved/give_media.dart';
import 'package:flutter_chan/saved/media_tasks.dart';
import 'package:flutter_chan/saved/photos_prompt.dart';
import 'package:flutter_chan/saved/photos_record.dart';
import 'package:flutter_chan/saved/report_failure.dart';
import 'package:flutter_chan/saved/saved_attachment.dart';
import 'package:flutter_chan/saved/saved_attachments_model.dart';
import 'package:flutter_chan/saved/saved_folders.dart';
import 'package:flutter_chan/saved/saved_lists_model.dart';
import 'package:flutter_chan/saved/saved_lists_ui.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/ui/dash_dialogs.dart';
import 'package:flutter_chan/ui/toast.dart';
import 'package:provider/provider.dart';

class SavedMediaViewerPage extends StatefulWidget {
  const SavedMediaViewerPage({
    super.key,
    required this.attachments,
    required this.initialIndex,
    required this.folders,
  });

  final List<SavedAttachment> attachments;
  final int initialIndex;
  final SavedFolders folders;

  @override
  State<SavedMediaViewerPage> createState() => _SavedMediaViewerPageState();
}

class _SavedMediaViewerPageState extends State<SavedMediaViewerPage> {
  late int _currentIndex = widget.initialIndex;
  late final List<SavedAttachment> _attachments = List.of(widget.attachments);

  // By file name, as each file is on its own.
  final MediaTasks _removals = MediaTasks();
  final MediaTasks _toPhotos = MediaTasks();
  final MediaTasks _shares = MediaTasks();

  @override
  void initState() {
    super.initState();
    for (final MediaTasks tasks in [_removals, _toPhotos, _shares]) {
      tasks.addListener(_rebuild);
    }
  }

  void _rebuild() => setState(() {});

  @override
  void dispose() {
    _removals.dispose();
    _toPhotos.dispose();
    _shares.dispose();
    super.dispose();
  }

  SavedAttachment get _current => _attachments[_currentIndex];

  List<SharedMediaViewerItem> get _items {
    return _attachments
        .map((SavedAttachment attachment) {
          final String path = widget.folders.mediaPath(attachment);

          return SharedMediaViewerItem(
            id: path,
            name: attachment.fileName,
            source: path,
            isVideo: attachment.isVideo,
            imageProvider: FileImage(File(path)),
            thumbnail: FileImage(
              File(widget.folders.thumbnailPath(attachment)),
            ),
          );
        })
        .toList(growable: false);
  }

  /// Asks where to search for the picture, or the frame the video shows:
  /// uploaded, as a saved file has no address the sites could fetch.
  Future<void> _search(BuildContext anchor) async {
    final SavedAttachment attachment = _current;
    final String path = widget.folders.mediaPath(attachment);
    final SearchImage? image;
    if (attachment.isVideo) {
      final Uint8List? frame = await MediaVideo.showing(path)?.currentFrame();
      image = frame == null ? null : SearchImage(frame);
    } else {
      image = await searchImageOf(File(path));
    }
    if (!anchor.mounted) {
      return;
    }
    if (image == null) {
      showToast(
        anchor,
        attachment.isVideo
            ? "The video hasn't shown a frame yet"
            : "Couldn't read this picture",
      );
      return;
    }
    await showUploadSearchMenu(
      anchor,
      image,
      what: attachment.isVideo ? 'This frame' : 'This image',
    );
  }

  Future<void> _saveToPhotos() async {
    final String fileName = _current.fileName;
    final String id = _current.id;
    final PhotosRecord? record = context.read<PhotosRecord?>();
    if (!await confirmSavingToPhotos(
          context,
          savedBefore: record?.contains(id) ?? false,
        ) ||
        !mounted) {
      return;
    }
    final PhotosPlace place = PhotosPlace.of(context.read<SettingsProvider>());
    if (await reportingFailure(
      context,
      () => _toPhotos.run(fileName, (_) async {
        if (await copySavedToPhotos(<String>[fileName], place: place) > 0) {
          throw Exception('gallery save failed');
        }
      }),
      message: "Couldn't save it to Photos",
    )) {
      await record?.add(<String>[id]);
    }
  }

  Future<void> _share(BuildContext button) async {
    final String fileName = _current.fileName;
    await reportingFailure(
      context,
      () => _shares.run(
        fileName,
        (_) => shareSaved(<String>[fileName], from: ShareAnchor(button)),
      ),
      message: "Couldn't share it",
    );
  }

  Future<void> _remove() async {
    final SavedAttachmentsProvider provider = context
        .read<SavedAttachmentsProvider>();
    final SavedAttachment attachment = _current;

    final bool? confirmed = await showDashDialog<bool>(
      context: context,
      builder: (dialogContext) => DashDialog(
        title: const Text('Delete attachment?'),
        content: Text(
          'This removes it from your saved attachments'
          '${provider.isSynced ? ', on your other devices too' : ''}.',
        ),
        actions: [
          DashDialogAction(
            isDefaultAction: true,
            child: const Text('Cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
          ),
          DashDialogAction(
            isDestructiveAction: true,
            child: const Text('Delete'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }

    final SavedListsProvider lists = context.read<SavedListsProvider>();
    final bool removed = await reportingFailure(
      context,
      () => _removals.run(
        attachment.fileName,
        (_) => provider.remove(attachment.id),
      ),
      message: "Couldn't delete it",
    );
    if (removed) {
      await lists.removeEverywhere(<String>[attachment.id]);
    }
    if (!removed || !mounted) {
      return;
    }

    if (_attachments.length == 1) {
      Navigator.of(context).maybePop();
      return;
    }
    setState(() {
      _attachments.remove(attachment);
      if (_currentIndex >= _attachments.length) {
        _currentIndex = _attachments.length - 1;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final String fileName = _current.fileName;
    final bool inPhotos =
        context.watch<PhotosRecord?>()?.contains(_current.id) ?? false;
    return SharedMediaViewer(
      items: _items,
      index: _currentIndex,
      onClose: () => Navigator.of(context).maybePop(),
      onIndexChanged: (int index) {
        setState(() {
          _currentIndex = index;
        });
      },
      actions: [
        SharedMediaViewerAction(
          icon: CupertinoIcons.trash,
          label: 'Delete',
          onPressed: (_) => _remove(),
          isBusy: _removals.isRunning(fileName),
        ),
        SharedMediaViewerAction(
          icon: inPhotos
              ? CupertinoIcons.checkmark_circle
              : CupertinoIcons.arrow_down_to_line,
          label: inPhotos ? 'In Photos, save again' : 'Save to Photos',
          onPressed: (_) => _saveToPhotos(),
          isBusy: _toPhotos.isRunning(fileName),
          isCompleted: _toPhotos.isDone(fileName),
        ),
        SharedMediaViewerAction(
          icon: CupertinoIcons.share,
          label: 'Share',
          onPressed: _share,
          isBusy: _shares.isRunning(fileName),
        ),
        SharedMediaViewerAction(
          icon: CupertinoIcons.text_badge_plus,
          label: 'Add to list',
          onPressed: (BuildContext button) =>
              showAddToList(context, button, <String>{_current.id}),
        ),
        SharedMediaViewerAction(
          icon: CupertinoIcons.search,
          label: _current.isVideo
              ? 'Search for this frame'
              : 'Search for this image',
          onPressed: _search,
        ),
      ],
    );
  }
}
