/// Analytics from the real Twilio call and text logs.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/theme/theme.dart';
import '../../engines/live/live_models.dart';
import '../../engines/live/live_providers.dart';
import '../live/live_widgets.dart';
import 'live_analytics.dart';

class AnalyticsScreen extends ConsumerStatefulWidget {
  const AnalyticsScreen({super.key});
  @override
  ConsumerState<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends ConsumerState<AnalyticsScreen> {
  int days = 7;

  @override
  Widget build(BuildContext context) {
    final calls = ref.watch(callLogProvider(days));
    final sms = ref.watch(smsProvider);
    String pct(double v) => '${(v * 100).toStringAsFixed(0)}%';
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Analytics',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
              ),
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
          ],
        ),
        const SizedBox(height: 14),
        LiveAsync<List<LiveCall>>(
          value: calls,
          builder: (list) {
            final a = analyzeCalls(list);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    KpiTile(
                        label: 'Calls',
                        value: '${a.total}',
                        sub: '${a.outbound} out · ${a.inbound} in',
                        icon: Icons.call_outlined),
                    KpiTile(
                        label: 'Contact rate',
                        value: pct(a.contactRate),
                        sub:
                            '${a.connectedOutbound} of ${a.outbound} outbound reached a person',
                        icon: Icons.person_outline,
                        color: PowerlineColors.stateConnected),
                    KpiTile(
                        label: 'Talk time',
                        value: formatDuration(a.talkSeconds),
                        sub:
                            'avg ${formatDuration(a.avgTalk.round())} per connected call',
                        icon: Icons.timer_outlined),
                    KpiTile(
                        label: 'Voicemail machines',
                        value: '${a.machine}',
                        icon: Icons.voicemail,
                        color: PowerlineColors.stateVoicemail),
                    KpiTile(
                        label: 'Abandoned',
                        value: '${a.abandoned}',
                        sub: '${pct(a.abandonRate)} of answered dialer calls',
                        icon: Icons.warning_amber,
                        color: a.abandonRate > 0.03
                            ? PowerlineColors.stateFailed
                            : null),
                    KpiTile(
                        label: 'Missed inbound',
                        value: '${a.missed}',
                        icon: Icons.phone_missed,
                        color: PowerlineColors.stateFailed),
                    KpiTile(
                        label: 'Handled by May',
                        value: '${a.mayCalls}',
                        icon: Icons.record_voice_over_outlined),
                    KpiTile(
                        label: 'Different numbers',
                        value: '${a.uniqueNumbers}',
                        icon: Icons.people_outline),
                  ],
                ),
                const SizedBox(height: 12),
                if (days > 1)
                  LivePanel(
                    title: 'Calls per day',
                    child: _PerDay(a.perDay, days),
                  ),
                if (days > 1) const SizedBox(height: 12),
                LivePanel(
                  title: 'Outcomes',
                  child: Wrap(
                    spacing: 24,
                    runSpacing: 8,
                    children: [
                      for (final e in {
                        'Connected': a.connected,
                        'No answer': a.noAnswer,
                        'Busy': a.busy,
                        'Voicemail machine': a.machine,
                        'Failed': a.failed,
                        'Abandoned': a.abandoned,
                      }.entries)
                        _Metric(e.key, '${e.value}'),
                    ],
                  ),
                ),
                if (a.dispositions.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  LivePanel(
                    title: 'Agent dispositions',
                    child: Wrap(
                      spacing: 24,
                      runSpacing: 8,
                      children: [
                        for (final e in a.dispositions.entries)
                          _Metric(e.key.replaceAll('_', ' '), '${e.value}'),
                      ],
                    ),
                  ),
                ],
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        LivePanel(
          title: 'Texts (last ${days == 1 ? 'day' : '$days days'})',
          child: LiveAsync<List<SmsMessage>>(
            value: sms,
            builder: (list) {
              final now = DateTime.now();
              final since = days == 1
                  ? DateTime(now.year, now.month, now.day)
                  : now.subtract(Duration(days: days));
              final s = analyzeSms(list, since: since);
              return Wrap(
                spacing: 24,
                runSpacing: 8,
                children: [
                  _Metric('Sent', '${s.sent}'),
                  _Metric('Received', '${s.received}'),
                  _Metric(
                      'Delivered', '${s.delivered} (${pct(s.deliveryRate)})'),
                  _Metric('Failed', '${s.failed}'),
                  _Metric('Conversations', '${s.conversations}'),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _Metric extends StatelessWidget {
  final String label, value;
  const _Metric(this.label, this.value);
  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value,
              style:
                  const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          Text(label,
              style: const TextStyle(
                  fontSize: 12, color: PowerlineColors.textSecondary)),
        ],
      );
}

class _PerDay extends StatelessWidget {
  final Map<DateTime, int> perDay;
  final int days;
  const _PerDay(this.perDay, this.days);
  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final list = [
      for (var i = days - 1; i >= 0; i--) today.subtract(Duration(days: i)),
    ];
    final max =
        list.fold<int>(0, (m, d) => (perDay[d] ?? 0) > m ? perDay[d]! : m);
    return SizedBox(
      height: 140,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final d in list)
            Expanded(
              child: Tooltip(
                message:
                    '${DateFormat.MMMd().format(d)}: ${perDay[d] ?? 0} calls',
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Container(
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      height: max == 0 ? 2 : 2 + 104 * (perDay[d] ?? 0) / max,
                      decoration: BoxDecoration(
                        color: (perDay[d] ?? 0) == 0
                            ? PowerlineColors.border
                            : PowerlineColors.cobalt,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      days <= 7 || d.day % 5 == 0
                          ? DateFormat(days <= 7 ? 'E' : 'd').format(d)
                          : '',
                      style: const TextStyle(
                          fontSize: 9, color: PowerlineColors.textSecondary),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
