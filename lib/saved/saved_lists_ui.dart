import 'package:flutter/cupertino.dart';
import 'package:flutter_chan/saved/saved_lists_model.dart';
import 'package:flutter_chan/ui/dash_dialogs.dart';
import 'package:flutter_chan/ui/dash_menu.dart';
import 'package:flutter_chan/ui/pills.dart';
import 'package:flutter_chan/ui/toast.dart';
import 'package:provider/provider.dart';

/// Asks what to call a list, [name] to start with when it's renamed; null if
/// they backed out or left it empty.
Future<String?> askListName(BuildContext context, {String? name}) async {
  final TextEditingController controller = TextEditingController(text: name);
  String? chosen;
  await showDashDialog<void>(
    context: context,
    builder: (dialogContext) {
      void done() {
        chosen = controller.text.trim();
        Navigator.of(dialogContext).pop();
      }

      return DashDialog(
        title: Text(name == null ? 'New list' : 'Rename list'),
        content: DashDialogField(
          controller: controller,
          placeholder: 'e.g. Wallpapers',
          autofocus: true,
          capitalize: true,
        ),
        actions: [
          DashDialogAction(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          DashDialogAction(
            isDefaultAction: true,
            onPressed: done,
            child: Text(name == null ? 'Create' : 'Rename'),
          ),
        ],
      );
    },
  );
  controller.dispose();
  final String? result = chosen;
  return result == null || result.isEmpty ? null : result;
}

/// The menu to put the saved files [ids] in a list, from [button]: each list,
/// ticked when they're all in it already, which tapped takes them out; and a
/// new list. Says what it did over [context].
Future<void> showAddToList(
  BuildContext context,
  BuildContext button,
  Set<String> ids,
) {
  final SavedListsProvider lists = context.read<SavedListsProvider>();
  return showDashMenu(
    button,
    title: 'Add to list',
    entries: [
      for (final SavedList list in lists.lists)
        DashMenuEntry(
          title: list.name,
          icon: CupertinoIcons.square_list,
          isSelected: list.members.containsAll(ids),
          onPressed: () async {
            if (list.members.containsAll(ids)) {
              await lists.remove(list.id, ids);
              if (context.mounted) {
                showToast(context, 'Removed from ${list.name}');
              }
            } else {
              await lists.add(list.id, ids);
              if (context.mounted) {
                showToast(context, 'Added to ${list.name}');
              }
            }
          },
        ),
      if (lists.lists.isNotEmpty) const DashMenuDivider(),
      DashMenuEntry(
        title: 'New list…',
        icon: CupertinoIcons.add,
        onPressed: () async {
          final String? name = await askListName(context);
          if (name == null) {
            return;
          }
          await lists.create(name, members: ids);
          if (context.mounted) {
            showToast(context, 'Added to $name');
          }
        },
      ),
    ],
  );
}

/// Asks for a name and makes an empty list of it; null if they backed out.
Future<SavedList?> createSavedList(BuildContext context) async {
  final String? name = await askListName(context);
  if (name == null || !context.mounted) {
    return null;
  }
  return context.read<SavedListsProvider>().create(name);
}

/// Saves [count] files with [save], which gives the ids of those that are
/// saved now, from a menu at [button]: to Saved only, or into a list too, or a new one (the
/// way to make the first), saying so over [context]. Without [ask] (the
/// setting is off), it saves at once.
Future<void> saveToList(
  BuildContext context,
  BuildContext button, {
  required Future<Set<String>> Function() save,
  int count = 1,
  bool ask = true,
}) async {
  if (!ask) {
    await save();
    return;
  }
  final SavedListsProvider lists = context.read<SavedListsProvider>();

  // Into the list once they're saved: a failed save leaves no trace in it.
  Future<void> saveInto(Future<SavedList?> Function() list) async {
    final SavedList? into = await list();
    if (into == null) {
      return;
    }
    final Set<String> saved = await save();
    if (saved.isEmpty) {
      return;
    }
    await lists.add(into.id, saved);
    // With some missing, [save] has said so.
    if (saved.length == count && context.mounted) {
      showToast(context, 'Saved to ${into.name}');
    }
  }

  await showDashMenu(
    button,
    title: 'Save to',
    entries: [
      DashMenuEntry(
        title: 'Saved only',
        icon: CupertinoIcons.add_circled,
        onPressed: save,
      ),
      const DashMenuDivider(),
      for (final SavedList list in lists.lists)
        DashMenuEntry(
          title: list.name,
          icon: CupertinoIcons.square_list,
          onPressed: () => saveInto(() async => list),
        ),
      DashMenuEntry(
        title: 'New list…',
        icon: CupertinoIcons.add,
        onPressed: () => saveInto(() async {
          final String? name = await askListName(context);
          return name == null ? null : lists.create(name);
        }),
      ),
    ],
  );
}

/// The Saved tab's lists, to show one: "All saved", then each, with how many of
/// its files are [here]; they're made with the top bar's New list. Holding
/// one down renames or deletes it.
class SavedListPills extends StatelessWidget {
  const SavedListPills({
    super.key,
    required this.chosen,
    required this.here,
    required this.onChanged,
  });

  /// The list shown; null for all of Saved.
  final String? chosen;

  /// The saved files on this device, by id.
  final Set<String> here;
  final ValueChanged<String?> onChanged;

  void _manage(BuildContext pill, SavedList list) {
    final SavedListsProvider lists = pill.read<SavedListsProvider>();
    showDashMenu(
      pill,
      title: list.name,
      entries: [
        DashMenuEntry(
          title: 'Rename',
          icon: CupertinoIcons.pencil,
          onPressed: () async {
            final String? name = await askListName(pill, name: list.name);
            if (name != null) {
              await lists.rename(list.id, name);
            }
          },
        ),
        DashMenuEntry(
          title: 'Delete list',
          icon: CupertinoIcons.trash,
          isDestructive: true,
          onPressed: () => _confirmDelete(pill, lists, list),
        ),
      ],
    );
  }

  void _confirmDelete(
    BuildContext context,
    SavedListsProvider lists,
    SavedList list,
  ) {
    showDashDialog<void>(
      context: context,
      builder: (dialogContext) => DashDialog(
        title: Text('Delete "${list.name}"?'),
        content: const Text('The files in it stay in Saved.'),
        actions: [
          DashDialogAction(
            isDefaultAction: true,
            child: const Text('Cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(),
          ),
          DashDialogAction(
            isDestructiveAction: true,
            child: const Text('Delete'),
            onPressed: () {
              Navigator.of(dialogContext).pop();
              if (chosen == list.id) {
                onChanged(null);
              }
              lists.delete(list.id);
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<SavedList> lists = context.watch<SavedListsProvider>().lists;
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        children: [
          // Not just "All": the images and videos pills below have one.
          FilterPill(
            label: 'All saved',
            count: here.length,
            selected: chosen == null,
            onTap: () => onChanged(null),
          ),
          for (final SavedList list in lists)
            Builder(
              builder: (BuildContext pill) => FilterPill(
                label: list.name,
                count: list.members.where(here.contains).length,
                selected: chosen == list.id,
                onTap: () => onChanged(list.id),
                onLongPress: () => _manage(pill, list),
              ),
            ),
        ],
      ),
    );
  }
}
