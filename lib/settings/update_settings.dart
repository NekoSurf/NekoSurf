import 'package:flutter/cupertino.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/settings/settings_widgets.dart';
import 'package:provider/provider.dart';

/// Which updates the app offers, on Android; on iPhone that's TestFlight's.
class UpdateSettings extends StatelessWidget {
  const UpdateSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final SettingsProvider settings = context.watch<SettingsProvider>();
    return SettingsGroup(
      title: 'Updates',
      children: [
        SettingsRow(
          icon: CupertinoIcons.lab_flask_solid,
          color: const Color(0xFFA78BFA),
          title: 'Get beta versions',
          subtitle:
              'Also offers betas when you open the app: new things sooner, '
              'but less tested. To go back to an older version, you have to '
              'delete the app first.',
          trailing: SettingsSwitch(
            value: settings.betaUpdates.value,
            onChanged: settings.betaUpdates.set,
          ),
        ),
      ],
    );
  }
}
