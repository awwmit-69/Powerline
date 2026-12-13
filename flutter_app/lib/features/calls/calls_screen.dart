/// Call log straight from Twilio, with dialer details from powerline-api.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/theme.dart';
import '../../engines/live/live_models.dart';
import '../../engines/live/live_providers.dart';
import '../../providers.dart';
import '../live/live_widgets.dart';

class CallsScreen extends ConsumerStatefulWidget {
  const CallsScreen({super.key});
  @override
  ConsumerState<CallsScreen> createState() => _CallsScreenState();
}

class _CallsScreenState extends ConsumerState<CallsScreen> {
  int days = 1;
  String filter = 'all';
  String query = '';

  bool _keep(LiveCall c) {
    final q = query.trim();
    if (q.isNotEmpty &&
        !c.remote.contains(q.replaceAll(RegExp(r'\D'), '')) &&
        !(c.name ?? '').toLowerCase().contains(q.toLowerCase())) {
      return false;
    }
    return switch (filter) {
      'inbound' => c.direction == 'inbound',
      'outbound' => c.direction == 'outbound',
      'connected' => c.connected,
      'missed' => c.missed,
      'machine' => c.machine,
      'abandoned' => c.abandoned,
      _ => true,
    };
  }

  @override
  Widget build(BuildContext context) {
    final log = ref.watch(callLogProvider(days));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text(
                'Calls',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
              ),
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 1, label: Text('Today')),
                  ButtonSegment(value: 7, label: Text('7 days')),
                  ButtonSegment(value: 30, label: Text('30 days')),
                ],
                selected: {days},
                onSelectionChanged: (v) => setState(() => days = v.first),
              ),
              DropdownButton<String>(
                value: filter,
                items: const [
                  DropdownMenuItem(value: 'all', child: Text('All calls')),
                  DropdownMenuItem(value: 'outbound', child: Text('Outbound')),
                  DropdownMenuItem(value: 'inbound', child: Text('Inbound')),
                  DropdownMenuItem(
                      value: 'connected', child: Text('Connected')),
                  DropdownMenuItem(value: 'missed', child: Text('Missed')),
                  DropdownMenuItem(
                      value: 'machine', child: Text('Voicemail machine')),
                  DropdownMenuItem(
                      value: 'abandoned', child: Text('Abandoned')),
                ],
                onChanged: (v) => setState(() => filter = v ?? 'all'),
              ),
              SizedBox(
                width: 220,
                child: TextField(
                  decoration: const InputDecoration(
                    isDense: true,
                    prefixIcon: Icon(Icons.search, size: 18),
                    hintText: 'Number or name',
                  ),
                  onChanged: (v) => setState(() => query = v),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: LiveAsync<List<LiveCall>>(
              value: log,
              builder: (calls) {
                final shown = calls.where(_keep).toList();
                if (shown.isEmpty) {
                  return EmptyNote(
                    calls.isEmpty
                        ? 'No calls in this period.'
                        : 'No calls match this filter.',
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        '${shown.length} calls · ${shown.where((c) => c.connected).length} connected · '
                        '${formatDuration(shown.fold<int>(0, (a, c) => a + (c.connected ? c.duration : 0)))} talk time',
                        style: const TextStyle(
                          color: PowerlineColors.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    for (final c in shown) _CallRow(c),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _CallRow extends ConsumerWidget {
  final LiveCall c;
  const _CallRow(this.c);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      child: ListTile(
        leading: Icon(
          c.direction == 'inbound' ? Icons.call_received : Icons.call_made,
          color: outcomeColor(c),
        ),
        title: Row(
          children: [
            Flexible(
              child: Text(
                c.name ?? fmtPhone(c.remote),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            OutcomeChip(c),
          ],
        ),
        subtitle: Text(
          [
            if (c.name != null) fmtPhone(c.remote),
            fmtWhen(c.startedAt?.toLocal()),
            if (c.duration > 0) formatDuration(c.duration),
            if (c.route == 'may') 'May',
            if (c.agentId != null) 'agent ${c.agentId}',
            if (c.disposition != null) c.disposition!,
          ].join(' · '),
          style: const TextStyle(fontSize: 12),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Call back',
              icon: const Icon(Icons.call_outlined, size: 18),
              onPressed: () async {
                try {
                  await ref
                      .read(callSessionProvider.notifier)
                      .placeLiveCall(c.remote);
                } catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Could not call: $e')),
                    );
                  }
                }
              },
            ),
            IconButton(
              tooltip: 'Text',
              icon: const Icon(Icons.sms_outlined, size: 18),
              onPressed: () =>
                  context.go('/messages?to=${Uri.encodeComponent(c.remote)}'),
            ),
          ],
        ),
      ),
    );
  }
}
