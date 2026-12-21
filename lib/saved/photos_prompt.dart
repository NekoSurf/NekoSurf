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
