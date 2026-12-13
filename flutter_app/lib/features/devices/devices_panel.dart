/// Device management panel: which browsers ring and get notifications.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/theme.dart';
import '../../domain/models/enums.dart';
import '../../providers.dart';

class DevicesPanel extends ConsumerWidget {
  const DevicesPanel({super.key});

  IconData _icon(DeviceType t) => switch (t) {
        DeviceType.windowsDesktop => Icons.desktop_windows,
        DeviceType.macDesktop => Icons.laptop_mac,
        DeviceType.androidPhone => Icons.phone_android,
        DeviceType.iphone => Icons.phone_iphone,
        DeviceType.webSession => Icons.public,
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = stateOf(ref);
    final repo = ref.read(appRepositoryProvider);

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Row(
          children: [
            Text(
              'Devices',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
          ],
        ),
        const SizedBox(height: 4),
        const Text(
          'Inbound calls ring every browser that is signed in with an agent ID. '
          'Use these switches to choose what each one rings and notifies for.',
          style: TextStyle(fontSize: 11, color: PowerlineColors.textSecondary),
        ),
        const SizedBox(height: 10),
        for (final d in s.devices)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(_icon(d.type)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  d.name,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                if (d.isThisDevice)
                                  const Padding(
                                    padding: EdgeInsets.only(left: 6),
                                    child: Chip(
                                      label: Text(
                                        'This device',
                                        style: TextStyle(fontSize: 9),
                                      ),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                  ),
                                if (d.revoked)
                                  const Padding(
                                    padding: EdgeInsets.only(left: 6),
                                    child: Chip(
                                      label: Text(
                                        'Revoked',
                                        style: TextStyle(fontSize: 9),
                                      ),
                                      backgroundColor:
                                          PowerlineColors.stateFailed,
                                    ),
                                  ),
                              ],
                            ),
                            Text(
                              '${d.type.name} · push: ${d.pushStatus} · last active ${_ago(d.lastActive)}',
                              style: const TextStyle(
                                fontSize: 11,
                                color: PowerlineColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 12,
                    children: [
                      _toggle(
                        'Ring',
                        d.ringEnabled,
                        (v) => repo.updateDevice(d.copyWith(ringEnabled: v)),
                      ),
                      _toggle(
                        'Msg notif',
                        d.messageNotifications,
                        (v) => repo.updateDevice(
                          d.copyWith(messageNotifications: v),
                        ),
                      ),
                      _toggle(
                        'VM notif',
                        d.voicemailNotifications,
                        (v) => repo.updateDevice(
                          d.copyWith(voicemailNotifications: v),
                        ),
                      ),
                      if (!d.isThisDevice)
                        TextButton.icon(
                          icon: const Icon(Icons.logout, size: 14),
                          label: Text(
                            d.revoked ? 'Revoked' : 'Revoke / log out',
                          ),
                          onPressed: d.revoked
                              ? null
                              : () => repo.updateDevice(
                                    d.copyWith(revoked: true),
                                  ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _toggle(String label, bool value, ValueChanged<bool> onChanged) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: const TextStyle(fontSize: 11)),
          Switch(value: value, onChanged: onChanged),
        ],
      );

  String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes}m ago';
    if (d.inHours < 24) return '${d.inHours}h ago';
    return '${d.inDays}d ago';
  }
}
