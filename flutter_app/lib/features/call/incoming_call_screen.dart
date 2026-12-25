/// Incoming live call overlay: answer or decline. A declined call rolls over
/// to May, or to voicemail when May is off.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/theme.dart';
import '../../core/util/phone.dart';
import '../../providers.dart';
import 'package:collection/collection.dart';

class IncomingCallOverlay extends ConsumerStatefulWidget {
  const IncomingCallOverlay({super.key});

  @override
  ConsumerState<IncomingCallOverlay> createState() =>
      _IncomingCallOverlayState();
}

class _IncomingCallOverlayState extends ConsumerState<IncomingCallOverlay> {
  @override
  Widget build(BuildContext context) {
    final session = ref.watch(callSessionProvider);
    if (session == null) return const SizedBox.shrink();
    final ctrl = ref.read(callSessionProvider.notifier);
    final s = stateOf(ref);
    final number = s.numbers.firstOrNull;

    return Positioned.fill(
      child: Container(
        color: Colors.black.withValues(alpha: 0.6),
        alignment: Alignment.center,
        child: Card(
          child: Container(
            width: 380,
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'INCOMING CALL',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.2,
                    color: PowerlineColors.stateRinging,
                  ),
                ),
                const SizedBox(height: 14),
                CircleAvatar(
                  radius: 34,
                  backgroundColor: PowerlineColors.raised,
                  child: Icon(
                    session.contact == null
                        ? Icons.person_off_outlined
                        : Icons.person,
                    size: 34,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  session.contact?.displayName ?? 'Unknown caller',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  PhoneNumberUtil.format(session.snapshot.remoteE164),
                  style: const TextStyle(color: PowerlineColors.textSecondary),
                ),
                if (number != null)
                  Text(
                    'to ${number.label} ${PhoneNumberUtil.format(number.e164)} · ring group: Sales',
                    style: const TextStyle(
                      fontSize: 11,
                      color: PowerlineColors.textSecondary,
                    ),
                  ),
                const SizedBox(height: 12),
                const SizedBox(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _RoundBtn(
                      color: PowerlineColors.stateFailed,
                      icon: Icons.call_end,
                      label: 'Decline',
                      onTap: () {
                        ctrl.reject();
                      },
                    ),
                    _RoundBtn(
                      color: PowerlineColors.stateConnected,
                      icon: Icons.call,
                      label: 'Answer',
                      onTap: () {
                        ctrl.accept();
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RoundBtn extends StatelessWidget {
  final Color color;
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _RoundBtn({
    required this.color,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: color,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Icon(icon, size: 24),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(label, style: const TextStyle(fontSize: 12)),
      ],
    );
  }
}
