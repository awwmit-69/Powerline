/// Home: today's real call and text numbers, live calls, live feed,
/// campaigns and agents, all from powerline-api.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/theme.dart';
import '../../engines/live/live_models.dart';
import '../../engines/live/live_providers.dart';
import '../live/live_widgets.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(liveSummaryProvider);
    final feed = ref.watch(liveFeedProvider);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Today',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
              ),
            ),
            if (summary.valueOrNull?.asOf != null)
              Text(
                'Updated ${fmtWhen(summary.valueOrNull!.asOf!.toLocal())}',
                style: const TextStyle(
                  fontSize: 12,
                  color: PowerlineColors.textSecondary,
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),
        LiveAsync<LiveSummary>(
          value: summary,
          builder: (s) => _Dashboard(s),
        ),
        const SizedBox(height: 12),
        LivePanel(
          title: 'Live feed',
          trailing: const _LiveDot(),
          child: LiveAsync<List<FeedEvent>>(
            value: feed,
            builder: (events) => FeedList(events),
          ),
        ),
      ],
    );
  }
}

class _Dashboard extends ConsumerWidget {
  final LiveSummary s;
  const _Dashboard(this.s);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = s.today;
    final answerRate =
        t.total == 0 ? '0%' : '${(100 * t.connected / t.total).round()}%';
    final ready = s.agents.where((a) => a.status == 'ready').length;
    final onCall = s.agents.where((a) => a.status == 'on_call').length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            KpiTile(
              label: 'Calls today',
              value: '${t.total}',
              sub: '${t.outbound} out · ${t.inbound} in',
              icon: Icons.call_outlined,
            ),
            KpiTile(
              label: 'Connected',
              value: '${t.connected}',
              sub: '$answerRate of all calls',
              icon: Icons.call,
              color: PowerlineColors.stateConnected,
            ),
            KpiTile(
              label: 'Missed inbound',
              value: '${t.missed}',
              icon: Icons.phone_missed,
              color: PowerlineColors.stateFailed,
            ),
            KpiTile(
              label: 'Talk time',
              value: formatDuration(t.talkSeconds),
              sub: '${t.machine} hit voicemail',
              icon: Icons.timer_outlined,
            ),
            KpiTile(
              label: 'Texts',
              value: '${t.smsOut + t.smsIn}',
              sub:
                  '${t.smsOut} sent · ${t.smsIn} received${t.smsFailed > 0 ? ' · ${t.smsFailed} failed' : ''}',
              icon: Icons.sms_outlined,
              color: t.smsFailed > 0 ? PowerlineColors.stateFailed : null,
            ),
            KpiTile(
              label: 'On calls now',
              value: '${s.live.length}',
              sub: '$ready ready · $onCall talking',
              icon: Icons.headset_mic_outlined,
              color: PowerlineColors.cobalt,
            ),
          ],
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, c) {
            final wide = c.maxWidth > 900;
            final left = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LivePanel(
                  title: 'Calls by hour',
                  child: s.hourly.isEmpty
                      ? const EmptyNote('No calls yet today.')
                      : HourlyBars(s.hourly),
                ),
                const SizedBox(height: 12),
                LivePanel(
                  title: 'Live calls (${s.live.length})',
                  child: _LiveCalls(s.live),
                ),
              ],
            );
            final right = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LivePanel(
                  title: 'Campaigns',
                  trailing: TextButton(
                    onPressed: () => context.go('/campaigns'),
                    child: const Text('Open'),
                  ),
                  child: _Campaigns(s.campaigns),
                ),
                const SizedBox(height: 12),
                LivePanel(title: 'Agents', child: _Agents(s.agents)),
              ],
            );
            if (!wide) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [left, const SizedBox(height: 12), right],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 3, child: left),
                const SizedBox(width: 12),
                Expanded(flex: 2, child: right),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _LiveCalls extends ConsumerWidget {
  final List<LiveCall> calls;
  const _LiveCalls(this.calls);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (calls.isEmpty) {
      return const EmptyNote('Nobody is on a call right now.');
    }
    return Column(
      children: [
        for (final c in calls)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              c.direction == 'inbound' ? Icons.call_received : Icons.call_made,
              color: outcomeColor(c),
            ),
            title: Text(c.name ?? fmtPhone(c.remote)),
            subtitle: Text(
              [
                if (c.name != null) fmtPhone(c.remote),
                c.outcome,
                if (c.route == 'may') 'May',
                if (c.agentId != null) 'agent ${c.agentId}',
                if (c.startedAt != null)
                  formatDuration(
                    DateTime.now().difference(c.startedAt!).inSeconds,
                  ),
              ].join(' · '),
            ),
            trailing: IconButton(
              tooltip: 'Hang up',
              icon: const Icon(Icons.call_end,
                  color: PowerlineColors.stateFailed),
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (d) => AlertDialog(
                    title: const Text('Hang up this call?'),
                    content:
                        Text('This ends the call with ${fmtPhone(c.remote)}.'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(d, false),
                        child: const Text('Cancel'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(d, true),
                        child: const Text('Hang up'),
                      ),
                    ],
                  ),
                );
                if (ok != true) return;
                final r = await ref
                    .read(powerlineApiProvider)
                    .post('/api/calls/${c.sid}/hangup');
                if (context.mounted && !r.ok) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(r.error ?? 'Could not hang up')),
                  );
                }
              },
            ),
          ),
      ],
    );
  }
}

class _Campaigns extends StatelessWidget {
  final List<LiveCampaign> campaigns;
  const _Campaigns(this.campaigns);
  @override
  Widget build(BuildContext context) {
    if (campaigns.isEmpty) {
      return const EmptyNote('No campaigns yet. Upload a list on Campaigns.');
    }
    return Column(
      children: [
        for (final c in campaigns.take(6))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      c.running
                          ? Icons.play_circle
                          : Icons.pause_circle_outline,
                      size: 16,
                      color: c.running
                          ? PowerlineColors.stateConnected
                          : PowerlineColors.textSecondary,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        c.name,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    Text(
                      '${c.stats.dialed} dialed · ${c.stats.humanAnswered} answered',
                      style: const TextStyle(
                        fontSize: 12,
                        color: PowerlineColors.textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                LinearProgressIndicator(
                  value: c.stats.leads == 0
                      ? 0
                      : 1 - c.stats.remaining / c.stats.leads,
                  minHeight: 4,
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _Agents extends StatelessWidget {
  final List<AgentLive> agents;
  const _Agents(this.agents);
  @override
  Widget build(BuildContext context) {
    if (agents.isEmpty) {
      return const EmptyNote('No agents signed in to the dialer.');
    }
    return Column(
      children: [
        for (final a in agents)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              Icons.person,
              color: switch (a.status) {
                'ready' => PowerlineColors.stateConnected,
                'on_call' => PowerlineColors.cobalt,
                'wrap' => PowerlineColors.stateRinging,
                _ => PowerlineColors.textSecondary,
              },
            ),
            title: Text(a.id),
            trailing: Text(a.status.replaceAll('_', ' ')),
          ),
      ],
    );
  }
}

class _LiveDot extends StatelessWidget {
  const _LiveDot();
  @override
  Widget build(BuildContext context) => const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.circle, size: 8, color: PowerlineColors.stateConnected),
          SizedBox(width: 4),
          Text('LIVE', style: TextStyle(fontSize: 11)),
        ],
      );
}
