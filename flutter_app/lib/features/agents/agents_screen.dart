/// May: her real calls, what callers told her, and her campaigns.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/theme.dart';
import '../../core/util/phone.dart';
import '../../engines/live/live_models.dart';
import '../../engines/live/live_providers.dart';
import '../../providers.dart';
import '../live/live_widgets.dart';

class AgentsScreen extends ConsumerWidget {
  const AgentsScreen({super.key});

  Future<void> _call(BuildContext context, WidgetRef ref) async {
    final ctrl = TextEditingController();
    final number = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Have May call a number'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(labelText: 'Phone number'),
          onSubmitted: (v) => Navigator.pop(d, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(d, ctrl.text),
            child: const Text('Next'),
          ),
        ],
      ),
    );
    if (number == null || !context.mounted) return;
    final e164 = PhoneNumberUtil.normalize(number);
    if (e164 == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('That is not a valid US number.')),
      );
      return;
    }
    try {
      await ref.read(twilioCallEngineProvider).startAiCall(e164);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('May is calling ${fmtPhone(e164)} now.')),
        );
      }
    } catch (e) {
      if (context.mounted && !'$e'.contains('cancelled')) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('May could not start the call: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final calls = ref.watch(callLogProvider(7));
    final feed = ref.watch(liveFeedProvider);
    final campaigns = ref.watch(campaignListProvider);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'May',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
              ),
            ),
            FilledButton.icon(
              onPressed: () => _call(context, ref),
              icon: const Icon(Icons.call_made),
              label: const Text('Have May call'),
            ),
          ],
        ),
        const SizedBox(height: 4),
        const Text(
          'May answers the main line when nobody picks up, takes calls from campaigns set to May, and books appointments Monday to Saturday, 9 to 6.',
          style: TextStyle(color: PowerlineColors.textSecondary),
        ),
        const SizedBox(height: 14),
        LiveAsync<List<LiveCall>>(
          value: calls,
          builder: (list) {
            final mine = list.where((c) => c.route == 'may').toList();
            final connected = mine.where((c) => c.connected).toList();
            final talk = connected.fold<int>(0, (a, c) => a + c.duration);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    KpiTile(
                        label: 'May calls (7 days)',
                        value: '${mine.length}',
                        icon: Icons.record_voice_over_outlined),
                    KpiTile(
                        label: 'Talked with a person',
                        value: '${connected.length}',
                        icon: Icons.call,
                        color: PowerlineColors.stateConnected),
                    KpiTile(
                        label: 'Talk time',
                        value: formatDuration(talk),
                        icon: Icons.timer_outlined),
                  ],
                ),
                const SizedBox(height: 12),
                LivePanel(
                  title: 'Recent May calls',
                  child: mine.isEmpty
                      ? const EmptyNote(
                          'May has not had a call in the last 7 days.')
                      : Column(
                          children: [
                            for (final c in mine.take(25))
                              ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: Icon(
                                  c.direction == 'inbound'
                                      ? Icons.call_received
                                      : Icons.call_made,
                                  color: outcomeColor(c),
                                ),
                                title: Text(c.name ?? fmtPhone(c.remote)),
                                subtitle: Text(
                                  '${fmtWhen(c.startedAt?.toLocal())} · ${formatDuration(c.duration)}',
                                ),
                                trailing: OutcomeChip(c),
                              ),
                          ],
                        ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        LivePanel(
          title: 'What callers told May',
          child: LiveAsync<List<FeedEvent>>(
            value: feed,
            builder: (events) {
              final mine = events
                  .where((e) =>
                      e.kind == 'may_summary' ||
                      (e.kind == 'dnc' && e.text.contains('May')))
                  .toList();
              return mine.isEmpty
                  ? const EmptyNote(
                      'Call summaries show up here after each May call once the ElevenLabs post-call webhook is connected.',
                    )
                  : FeedList(mine);
            },
          ),
        ),
        const SizedBox(height: 12),
        LivePanel(
          title: 'Campaigns May answers',
          child: LiveAsync<List<LiveCampaign>>(
            value: campaigns,
            builder: (list) {
              final mine = list.where((c) => c.usesMay).toList();
              if (mine.isEmpty) {
                return const EmptyNote(
                    'No campaigns are set to May. Pick "May" when you create a campaign.');
              }
              return Column(
                children: [
                  for (final c in mine)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(c.name),
                      subtitle: Text(
                        '${c.stats.dialed} dialed · ${c.stats.humanAnswered} answered · ${c.stats.remaining} left',
                      ),
                      trailing: Text(c.status),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}
