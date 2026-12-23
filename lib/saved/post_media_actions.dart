import 'package:flutter/cupertino.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/saved/download_folder.dart';
import 'package:flutter_chan/saved/downloads.dart';
import 'package:flutter_chan/saved/give_media.dart';
import 'package:flutter_chan/saved/media_tasks.dart';
import 'package:flutter_chan/saved/photos_prompt.dart';
import 'package:flutter_chan/saved/photos_record.dart';
import 'package:flutter_chan/saved/report_failure.dart';
import 'package:flutter_chan/saved/saved_attachments_model.dart';
import 'package:flutter_chan/saved/saved_lists_model.dart';
import 'package:flutter_chan/saved/saved_lists_ui.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/ui/haptics.dart';
import 'package:flutter_chan/ui/toast.dart';
import 'package:provider/provider.dart';

// Saving, saving to Photos and sharing a post's file, from the viewer's
// buttons or from what holding a post or picture offers. Each acts on the
// post it's given, even if what's on screen moves on meanwhile; [tasks], when
// given, show how far along it is, and without them a toast says it's done.

/// What saving or sharing calls [post]'s file.
String givenNameOf(BuildContext context, Post post) =>
    context.read<SettingsProvider>().serverFileNames.value
    ? post.uploadName
    : post.posterFileName;

/// Saves [post]'s file to the Saved tab; with lists, from a menu at [button]
/// that can put it in one too.
Future<void> savePostMedia(
  BuildContext context,
  BuildContext button,
  Post post, {
  bool toast = false,
}) async {
  final SavedAttachmentsProvider saved = context
      .read<SavedAttachmentsProvider>();
  final String name = givenNameOf(context, post);
  await saveToList(
    context,
    button,
    ask: context.read<SettingsProvider>().askListOnSave.value,
    save: () async {
      keepFeedback();
      final bool done = await reportingFailure(
        context,
        () => saved.save(post, fileName: name),
        message: "Couldn't save it",
      );
      if (done && toast && context.mounted) {
        showToast(context, 'Saved');
      }
      return <String>{if (done) post.uploadId};
    },
  );
}

/// Takes [post]'s file out of the Saved tab, and out of its lists.
Future<void> removeSavedPostMedia(
  BuildContext context,
  Post post, {
  MediaTasks? tasks,
}) async {
  final String key = post.uploadId;
  final SavedAttachmentsProvider saved = context
      .read<SavedAttachmentsProvider>();
  final SavedListsProvider lists = context.read<SavedListsProvider>();
  if (await reportingFailure(
    context,
    () => tasks == null
        ? saved.remove(key)
        : tasks.run(key, (_) => saved.remove(key)),
    message: "Couldn't delete it",
  )) {
    await lists.removeEverywhere(<String>[key]);
    if (tasks == null && context.mounted) {
      showToast(context, 'Removed from Saved');
    }
  }
}

/// Saves [post]'s file to Photos, asking first if it was saved there before;
/// with a folder per thread, into [threadFolder].
Future<void> savePostToPhotos(
  BuildContext context,
  Post post, {
  String? threadFolder,
  MediaTasks? tasks,
}) async {
  final String name = givenNameOf(context, post);
  final PhotosRecord? record = context.read<PhotosRecord?>();
  if (!await confirmSavingToPhotos(
        context,
        savedBefore: record?.contains(post.uploadId) ?? false,
      ) ||
      !context.mounted) {
    return;
  }
  keepFeedback();
  final PhotosPlace place = PhotosPlace.of(
    context.read<SettingsProvider>(),
    threadFolder: threadFolder,
  );
  Future<void> download(SaveProgress onProgress) => downloadToPhotos(
    post.fileUrl,
    name,
    place: place,
    onProgress: onProgress,
  );
  if (await reportingFailure(
    context,
    () => tasks == null ? download((_) {}) : tasks.run(post.uploadId, download),
  )) {
    await record?.add(<String>[post.uploadId]);
    if (tasks == null && context.mounted) {
      showToast(context, 'Saved to Photos');
    }
  }
}

/// Gets [post]'s file ready to share, and opens the share sheet at [button]
/// once it's free.
Future<void> sharePostMedia(
  BuildContext context,
  BuildContext button,
  Post post, {
  MediaTasks? tasks,
}) async {
  final String name = givenNameOf(context, post);
  Future<void> share(SaveProgress onProgress) => shareDownload(
    post.fileUrl,
    name,
    from: ShareAnchor(button),
    onProgress: onProgress,
  );
  await reportingFailure(
    context,
    () => tasks == null ? share((_) {}) : tasks.run(post.uploadId, share),
  );
}
