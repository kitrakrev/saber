import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/settings/settings_button.dart';
import 'package:saber/data/drive/drive_store.dart';
import 'package:saber/data/drive/drive_syncer.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/i18n/strings.g.dart';

/// Lets the user connect Google Drive, and shows the state of the sync.
class DriveProfile extends StatefulWidget {
  const new({super.key});

  @override
  State<DriveProfile> createState() => _DriveProfileState();
}

class _DriveProfileState extends State<DriveProfile> {
  static final log = Logger('DriveProfile');
  var _isSigningIn = false;

  Future<void> _connect() async {
    setState(() => _isSigningIn = true);
    try {
      await DriveAuth.signIn();
      stows.driveSyncEnabled.value = true;
      DriveSyncer.instance.sync();
    } catch (e, st) {
      log.warning('Failed to sign in: $e', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _isSigningIn = false);
    }
  }

  Future<void> _disconnect() async {
    stows.driveSyncEnabled.value = false;
    // a different account might be used next time
    stows.driveSyncIndex.value = {};
    await DriveAuth.signOut();
  }

  @override
  Widget build(BuildContext context) {
    final syncer = DriveSyncer.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([
        stows.driveSyncEnabled,
        syncer.isSyncing,
        syncer.lastError,
      ]),
      builder: (context, _) {
        if (!stows.driveSyncEnabled.value) {
          return SettingsButton(
            title: t.settings.drive.connect,
            subtitle: DriveAuth.isConfigured
                ? t.settings.drive.connectDescription
                : t.settings.drive.notConfigured,
            icon: Icons.add_to_drive,
            onPressed: DriveAuth.isConfigured && !_isSigningIn
                ? _connect
                : null,
          );
        }
        return Column(
          children: [
            SettingsButton(
              title: t.settings.drive.syncNow,
              subtitle: syncer.isSyncing.value
                  ? t.settings.drive.syncing
                  : syncer.lastError.value ?? t.settings.drive.upToDate,
              icon: syncer.isSyncing.value ? Icons.sync : Icons.cloud_done,
              onPressed: syncer.isSyncing.value ? null : syncer.sync,
            ),
            SettingsButton(
              title: t.settings.drive.disconnect,
              subtitle: t.settings.drive.disconnectDescription,
              icon: Icons.logout,
              onPressed: _disconnect,
            ),
          ],
        );
      },
    );
  }
}
