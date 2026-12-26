import 'package:flutter/widgets.dart';
import 'package:flutter_chan/saved/report_failure.dart';
import 'package:flutter_chan/saved/saved_attachment.dart';
import 'package:flutter_chan/saved/saved_attachments_model.dart';
import 'package:flutter_chan/saved/saved_lists_model.dart';
import 'package:flutter_chan/ui/dash_dialogs.dart';
import 'package:flutter_chan/ui/toast.dart';
import 'package:provider/provider.dart';

/// Asks whether the saved files [gone], deleted on this device outside the
/// app, go from iCloud and the other devices too, or come back from there,
/// and does it. Dismissed, it does neither.
Future<void> askAboutGoneFiles(
  BuildContext context,
  List<SavedAttachment> gone,
) async {
  final bool one = gone.length == 1;
  final bool? delete = await showDashDialog<bool>(
    context: context,
    builder: (dialogContext) => DashDialog(
      title: Text(
        one
            ? 'Delete this file everywhere?'
            : 'Delete ${gone.length} files everywhere?',
      ),
      content: Text(
        one
            ? '${gone.single.fileName} is gone from this device, as when you '
                  'delete it in the Files app. Delete it from iCloud and your '
                  'other devices too, or bring it back?'
            : "They're gone from this device, as when you delete them in the "
                  'Files app. Delete them from iCloud and your other devices '
                  'too, or bring them back?',
      ),
      actions: [
        DashDialogAction(
          isDefaultAction: true,
          child: const Text('Bring back'),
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
  if (delete == null || !context.mounted) {
    return;
  }

  final SavedAttachmentsProvider saved = context
      .read<SavedAttachmentsProvider>();
  if (delete) {
    final SavedListsProvider lists = context.read<SavedListsProvider>();
    if (await reportingFailure(
      context,
      () => saved.removeFiles(<String>{for (final a in gone) a.fileName}),
      message: "Couldn't delete them",
    )) {
      await lists.removeEverywhere(<String>[for (final a in gone) a.id]);
    }
    return;
  }
  final int lacking = await saved.bringBack(gone);
  if (lacking > 0 && context.mounted) {
    showToast(
      context,
      one ? "iCloud doesn't have it" : "iCloud doesn't have $lacking of them",
    );
  }
}
