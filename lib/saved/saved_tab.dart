import 'package:flutter/cupertino.dart';
import 'package:flutter_chan/saved/download_folder.dart';
import 'package:flutter_chan/saved/give_media.dart';
import 'package:flutter_chan/saved/photos_prompt.dart';
import 'package:flutter_chan/saved/photos_record.dart';
import 'package:flutter_chan/saved/report_failure.dart';
import 'package:flutter_chan/saved/saved_attachment.dart';
import 'package:flutter_chan/saved/saved_attachments_model.dart';
import 'package:flutter_chan/saved/saved_browsing.dart';
import 'package:flutter_chan/saved/saved_grid.dart';
import 'package:flutter_chan/saved/saved_lists_model.dart';
import 'package:flutter_chan/saved/saved_lists_ui.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/dash_dialogs.dart';
import 'package:flutter_chan/ui/dash_header.dart';
import 'package:flutter_chan/ui/dash_menu.dart';
import 'package:flutter_chan/ui/dash_scaffold.dart';
import 'package:flutter_chan/ui/haptics.dart';
import 'package:flutter_chan/ui/pinch_to_resize.dart';
import 'package:flutter_chan/ui/toast.dart';
import 'package:provider/provider.dart';

/// The saved files: a tab, or, with the tab turned off, a page opened from
/// History ([asPage]).
class SavedTab extends StatefulWidget {
  const SavedTab({super.key, this.asPage = false});

  /// Pushed as a page, with no tab bar under it.
  final bool asPage;

  @override
  State<SavedTab> createState() => _SavedTabState();
}

class _SavedTabState extends State<SavedTab> {
  late final SavedBrowsing browsing = SavedBrowsing(
    Provider.of<SettingsProvider>(context, listen: false),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Leaving the tab ends a selection.
    if (!TickerMode.valuesOf(context).enabled && browsing.selecting) {
      browsing.setSelecting(false);
    }
  }

  @override
  void dispose() {
    browsing.dispose();
    super.dispose();
  }

  /// What's selected whose files are here: not ones still in iCloud.
  List<String> _selectedHere(SavedAttachmentsProvider saved) =>
      saved.filesHere(browsing.selected).toList();

  Future<void> _saveSelectedToPhotos(SavedAttachmentsProvider saved) async {
    final List<String> names = _selectedHere(saved);
    if (!await confirmSavingToPhotos(context, count: names.length) ||
        !mounted) {
      return;
    }
    keepFeedback();
    int failed = 0;
    final Set<String> copied = <String>{};
    final PhotosRecord? record = context.read<PhotosRecord?>();
    final bool ran = await reportingFailure(context, () async {
      failed = await copySavedToPhotos(
        names,
        place: PhotosPlace.of(context.read<SettingsProvider>()),
        onSaved: copied.add,
      );
    });
    await record?.add(_idsOf(saved, copied));
    if (ran && mounted) {
      showToast(
        context,
        failed == 0
            ? 'Saved ${names.length} to Photos'
            : '$failed of ${names.length} failed to save',
      );
    }
  }

  void _confirmDeleteSelected(SavedAttachmentsProvider saved) {
    _confirm(
      title: 'Delete ${browsing.selected.length} items?',
      message:
          'They will be removed from your saved attachments'
          '${saved.isSynced ? ', on your other devices too' : ''}.',
      action: 'Delete',
      onConfirmed: () async {
        final Set<String> names = browsing.selected.toSet();
        final Set<String> ids = _idsOf(saved, names);
        final SavedListsProvider lists = context.read<SavedListsProvider>();
        if (await reportingFailure(
          context,
          () => saved.removeFiles(names),
          message: "Couldn't delete them",
        )) {
          await lists.removeEverywhere(ids);
        }
        browsing.setSelecting(false);
      },
    );
  }

  void _confirm({
    required String title,
    required String message,
    required String action,
    required VoidCallback onConfirmed,
  }) {
    showDashDialog<void>(
      context: context,
      builder: (dialogContext) => DashDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          DashDialogAction(
            isDefaultAction: true,
            child: const Text('Cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(),
          ),
          DashDialogAction(
            isDestructiveAction: true,
            child: Text(action),
            onPressed: () {
              Navigator.of(dialogContext).pop();
              onConfirmed();
            },
          ),
        ],
      ),
    );
  }

  /// The ids of the saved files named [fileNames], as lists keep them.
  Set<String> _idsOf(SavedAttachmentsProvider saved, Set<String> fileNames) =>
      <String>{
        for (final SavedAttachment a in saved.attachments)
          if (fileNames.contains(a.fileName)) a.id,
      };

  Future<void> _removeSelectedFromList(
    SavedAttachmentsProvider saved,
    SavedList list,
  ) async {
    final int count = browsing.selected.length;
    await context.read<SavedListsProvider>().remove(
      list.id,
      _idsOf(saved, browsing.selected),
    );
    browsing.setSelecting(false);
    if (mounted) {
      showToast(
        context,
        'Removed ${count == 1 ? '1 file' : '$count files'} from ${list.name}',
      );
    }
  }

  List<Widget> _selectingActions(SavedAttachmentsProvider saved) {
    final bool hasSelection = browsing.selected.isNotEmpty;
    final bool hasFiles = saved.filesHere(browsing.selected).isNotEmpty;
    final SavedListsProvider lists = context.watch<SavedListsProvider>();
    final SavedList? list = browsing.shownList(lists);
    return [
      Builder(
        builder: (BuildContext button) => DashIconButton(
          label: 'Add to list',
          icon: const Icon(CupertinoIcons.text_badge_plus),
          onPressed: hasSelection
              ? () => showAddToList(
                  context,
                  button,
                  _idsOf(saved, browsing.selected),
                )
              : null,
        ),
      ),
      DashIconButton(
        label: 'Save to Photos',
        icon: const Icon(CupertinoIcons.arrow_down_to_line),
        onPressed: hasFiles ? () => _saveSelectedToPhotos(saved) : null,
      ),
      Builder(
        builder: (BuildContext button) => DashIconButton(
          label: 'Share',
          icon: const Icon(CupertinoIcons.share),
          onPressed: hasFiles
              ? () => reportingFailure(
                  context,
                  () => shareSaved(
                    _selectedHere(saved),
                    from: ShareAnchor(button),
                  ),
                  message: "Couldn't share it",
                )
              : null,
        ),
      ),
      DashIconButton(
        label: 'Delete',
        icon: const Icon(CupertinoIcons.trash, color: DashColors.danger),
        onPressed: hasSelection ? () => _confirmDeleteSelected(saved) : null,
      ),
      DashMenuButton(
        menuChildren: [
          DashMenuEntry(
            title: 'Select all',
            icon: CupertinoIcons.checkmark_circle_fill,
            onPressed: () => browsing.selectAll(
              browsing.visible(saved.attachments, list: list),
            ),
          ),
          DashMenuEntry(
            title: 'Deselect all',
            icon: CupertinoIcons.circle,
            onPressed: browsing.deselectAll,
          ),
          if (list != null && hasSelection) ...[
            const DashMenuDivider(),
            DashMenuEntry(
              title: 'Remove from ${list.name}',
              icon: CupertinoIcons.minus_circle,
              onPressed: () => _removeSelectedFromList(saved, list),
            ),
          ],
        ],
      ),
      DashIconButton(
        label: 'Stop selecting',
        icon: const Icon(CupertinoIcons.xmark),
        onPressed: () => browsing.setSelecting(false),
      ),
    ];
  }

  /// Makes a list and shows it.
  Future<void> _newList() async {
    final SavedList? list = await createSavedList(context);
    if (list != null) {
      browsing.setList(list.id);
    }
  }

  List<Widget> _browsingActions(SavedAttachmentsProvider saved) {
    return [
      DashIconButton(
        label: 'New list',
        icon: const Icon(CupertinoIcons.folder_badge_plus),
        onPressed: _newList,
      ),
      DashMenuButton(
        menuChildren: [
          DashMenuEntry(
            title: 'Select',
            icon: CupertinoIcons.checkmark_circle,
            onPressed: () => browsing.setSelecting(true),
          ),
          const DashMenuDivider(),
          DashMenuEntry(
            title: 'Newest first',
            icon: CupertinoIcons.arrow_down,
            isSelected: !browsing.shuffled && browsing.newestFirst,
            onPressed: () => browsing.setNewestFirst(true),
          ),
          DashMenuEntry(
            title: 'Oldest first',
            icon: CupertinoIcons.arrow_up,
            isSelected: !browsing.shuffled && !browsing.newestFirst,
            onPressed: () => browsing.setNewestFirst(false),
          ),
          DashMenuEntry(
            title: 'Random',
            icon: CupertinoIcons.shuffle,
            isSelected: browsing.shuffled,
            onPressed: browsing.shuffle,
          ),
          const DashMenuDivider(),
          DashMenuEntry(
            title: 'Clear attachments',
            icon: CupertinoIcons.trash,
            isDestructive: true,
            onPressed: () => _confirm(
              title: 'Clear all attachments?',
              message:
                  'This permanently deletes all saved attachments from the '
                  'app${saved.isSynced ? ' and your other devices' : ''}.',
              action: 'Clear',
              onConfirmed: () async {
                final Set<String> ids = <String>{
                  for (final SavedAttachment a in saved.attachments) a.id,
                };
                final SavedListsProvider lists = context
                    .read<SavedListsProvider>();
                if (await reportingFailure(
                  context,
                  saved.clear,
                  message: "Couldn't delete them",
                )) {
                  await lists.removeEverywhere(ids);
                }
              },
            ),
          ),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final SavedAttachmentsProvider saved =
        Provider.of<SavedAttachmentsProvider>(context);
    return ListenableBuilder(
      listenable: browsing,
      builder: (context, _) => PinchToResize(
        onPinch: browsing.resize,
        child: DashScaffold(
          title: !browsing.selecting
              ? 'Saved'
              : browsing.selected.isEmpty
              ? 'Select Items'
              : '${browsing.selected.length} Selected',
          actions: browsing.selecting
              ? _selectingActions(saved)
              : _browsingActions(saved),
          reserveTabBarSpace: !widget.asPage,
          slivers: [SavedGrid(browsing: browsing)],
        ),
      ),
    );
  }
}
