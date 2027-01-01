import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../live/live_papers.dart';
import '../sync_schedule.dart';
import 'sync_badge.dart';

/// How many of the user's devices are connected directly. They find each other without it; pressing it makes them try at once.
class NearDevicesButton extends StatelessWidget {
  const NearDevicesButton({super.key, required this.app});
  final AppServices app;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: app.live,
    builder: (context, _) {
      final n = app.live.connected;
      return IconButton(
        tooltip: n == 0 ? 'Devices on this network' : '$n ${n == 1 ? 'device' : 'devices'} connected',
        onPressed: () => showNearDevices(context, app),
        icon: Badge.count(
          count: n,
          isLabelVisible: n > 0,
          backgroundColor: Theme.of(context).colorScheme.primary,
          textColor: Theme.of(context).colorScheme.onPrimary,
          child: const Icon(Icons.devices),
        ),
      );
    },
  );
}

/// Looks for the user's other devices and shows them, as they come and go.
Future<void> showNearDevices(BuildContext context, AppServices app) async {
  // They find each other through the user's Drive.
  if (app.sync.state.value case SyncState.off || SyncState.signedOut) return connectDrive(context, app);
  void search() {
    app.live.search();
    app.sync.atOnce().ignore();
  }

  search();
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: ListenableBuilder(
        listenable: app.live,
        builder: (_, _) => Text(switch (app.live.connected) {
          0 => 'No device connected',
          1 => '1 device connected',
          final n => '$n devices connected',
        }),
      ),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: ListenableBuilder(
            listenable: app.live,
            builder: (_, _) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final d in app.live.devices) _DeviceRow(d),
                const SizedBox(height: 12),
                Text(
                  'Marks appear at once on devices in the same network that have Paperdesk open. '
                  'This device is called "${app.live.name}".',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: search, child: const Text('Search again')),
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('OK')),
      ],
    ),
  );
}

class _DeviceRow extends StatelessWidget {
  const _DeviceRow(this.device);
  final LiveDevice device;

  @override
  Widget build(BuildContext context) {
    final colours = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        device.name.startsWith('iPad') ? Icons.tablet_mac : Icons.computer,
        color: device.state == LiveState.connected ? colours.primary : colours.outline,
      ),
      title: Text(device.name),
      subtitle: Text(switch (device.state) {
        LiveState.connected => 'Connected',
        LiveState.connecting => 'Looking for it…',
        LiveState.away => 'Not found on this network',
      }),
      trailing: switch (device.state) {
        LiveState.connected => Icon(Icons.check_circle, color: colours.primary),
        LiveState.connecting => const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
        LiveState.away => null,
      },
    );
  }
}
