import 'package:flutter/cupertino.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/ui/dash_dialogs.dart';
import 'package:provider/provider.dart';

/// Whether to go on saving [count] files to Photos: asks first, if that's
/// the setting, as Photos shows them outside the app. A file [savedBefore]
/// always asks, as saving it again adds another copy.
Future<bool> confirmSavingToPhotos(
  BuildContext context, {
  int count = 1,
  bool savedBefore = false,
}) async {
  if (savedBefore) {
    return _confirmSavingAgain(context);
  }
  if (!context.read<SettingsProvider>().askBeforePhotos.value) {
    return true;
  }
  final String what = count == 1 ? 'it' : 'them';
  final bool? confirmed = await showDashDialog<bool>(
    context: context,
    builder: (dialogContext) => DashDialog(
      title: Text(count == 1 ? 'Save to Photos?' : 'Save $count to Photos?'),
      content: Text(
        'Photos shows $what in your library, and may pick $what for '
        'Memories and widgets.',
      ),
      actions: [
        DashDialogAction(
          child: const Text('Cancel'),
          onPressed: () => Navigator.of(dialogContext).pop(false),
        ),
        DashDialogAction(
          isDefaultAction: true,
          child: const Text('Save'),
          onPressed: () => Navigator.of(dialogContext).pop(true),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

/// Which of several files to save to Photos, some saved there before.
enum SavingAgain { onlyNew, all }

/// Asks what to do about the [savedBefore] of [count] files that were saved to
/// Photos before; null to save none.
Future<SavingAgain?> askSavingAgain(
  BuildContext context, {
  required int count,
  required int savedBefore,
}) {
  final int fresh = count - savedBefore;
  return showDashDialog<SavingAgain>(
    context: context,
    builder: (dialogContext) => DashDialog(
      title: Text(
        fresh == 0
            ? 'Already in Photos'
            : '$savedBefore of $count already in Photos',
      ),
      content: const Text(
        'Saving a file again adds another copy, unless you deleted it there.',
      ),
      actions: [
        DashDialogAction(
          child: const Text('Cancel'),
          onPressed: () => Navigator.of(dialogContext).pop(),
        ),
        DashDialogAction(
          isDefaultAction: fresh == 0,
          child: Text(fresh == 0 ? 'Save again' : 'Save all'),
          onPressed: () => Navigator.of(dialogContext).pop(SavingAgain.all),
        ),
        if (fresh > 0)
          DashDialogAction(
            isDefaultAction: true,
            child: Text('Save $fresh new'),
            onPressed: () =>
                Navigator.of(dialogContext).pop(SavingAgain.onlyNew),
          ),
      ],
    ),
  );
}

Future<bool> _confirmSavingAgain(BuildContext context) async {
  final bool? confirmed = await showDashDialog<bool>(
    context: context,
    builder: (dialogContext) => DashDialog(
      title: const Text('Already in Photos'),
      content: const Text(
        'You saved this to Photos before. Saving it again adds another copy, '
        'unless you deleted it there.',
      ),
      actions: [
        DashDialogAction(
          child: const Text('Cancel'),
          onPressed: () => Navigator.of(dialogContext).pop(false),
        ),
        DashDialogAction(
          isDefaultAction: true,
          child: const Text('Save again'),
          onPressed: () => Navigator.of(dialogContext).pop(true),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}
