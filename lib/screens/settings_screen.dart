import 'package:material_ui/material_ui.dart';

import '../services/default_app.dart';
import '../services/updater.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));

  @override
  Widget build(BuildContext context) {
    final version = Updater.supported ? appVersion : (appVersion == '0.0.0' ? 'Preview' : appVersion);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          ListTile(
            leading: const Icon(Icons.system_update_outlined),
            title: const Text('Check for updates'),
            subtitle: Text('Installed version: $version'),
            onTap: () => Updater.checkManually(context),
          ),
          ListTile(
            leading: const Icon(Icons.task_alt_outlined),
            title: const Text('Set as default reader'),
            subtitle: const Text('Open PDF files with PDF Reader'),
            onTap: () => setAsDefaultReader(context),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: const Text('About'),
            subtitle: const Text('A personal, offline document reader. No ads, no tracking.\n'
                'The internet is only used to look for app updates.'),
            isThreeLine: true,
            onTap: () => showAboutDialog(context: context, applicationName: 'PDF Reader', applicationVersion: version),
          ),
        ],
      ),
    );
  }
}
