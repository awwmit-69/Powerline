/// Shared building blocks for screens that show live PowerLine data.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/theme/theme.dart';
import '../../core/util/phone.dart';
import '../../engines/live/live_models.dart';
import '../../engines/live/live_providers.dart';

String fmtPhone(String? e164) =>
    e164 == null || e164.isEmpty ? 'Unknown' : PhoneNumberUtil.format(e164);

String fmtWhen(DateTime? t) {
  if (t == null) return '';
  final now = DateTime.now();
  final sameDay =
      t.year == now.year && t.month == now.month && t.day == now.day;
  return sameDay
      ? DateFormat.jm().format(t)
      : DateFormat('MMM d, h:mm a').format(t);
}

class LivePanel extends StatelessWidget {
  final String title;
  final Widget child;
  final Widget? trailing;
  final EdgeInsets padding;
  const LivePanel({
    super.key,
    required this.title,
    required this.child,
    this.trailing,
    this.padding = const EdgeInsets.all(16),
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
                  ),
                ),
                if (trailing != null) trailing!,
              ],
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}

class KpiTile extends StatelessWidget {
  final String label;
  final String value;
  final String? sub;
  final Color? color;
  final IconData icon;
  const KpiTile({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    this.sub,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 180,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    icon,
                    size: 16,
                    color: color ?? PowerlineColors.textSecondary,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      label,
                      style: const TextStyle(
                        fontSize: 12,
                        color: PowerlineColors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (sub != null)
                Text(
                  sub!,
                  style: const TextStyle(
                    fontSize: 11,
                    color: PowerlineColors.textSecondary,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Renders an AsyncValue from powerline-api with honest empty/error states.
class LiveAsync<T> extends ConsumerWidget {
  final AsyncValue<T> value;
  final Widget Function(T data) builder;
  final String? emptyText;
  final bool Function(T data)? isEmpty;
  const LiveAsync({
    super.key,
    required this.value,
    required this.builder,
    this.emptyText,
    this.isEmpty,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final api = ref.watch(powerlineApiProvider);
    if (!api.configured) return const NotConnectedNotice();
    return value.when(
      data: (d) => (isEmpty != null && isEmpty!(d) && emptyText != null)
          ? EmptyNote(emptyText!)
          : builder(d),
      loading: () => const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) {
        if (value.hasValue) return builder(value.requireValue);
        if (e is LiveDataException && e.signedOut) {
          return _Notice(
            icon: Icons.lock_outline,
            text: 'Sign in to see live data.',
            action: FilledButton(
              onPressed: () async {
                await api.signIn();
                ref.invalidateSelf(value);
              },
              child: const Text('Sign in'),
            ),
          );
        }
        return _Notice(
          icon: Icons.error_outline,
          text: 'Could not load live data: $e',
          color: PowerlineColors.stateFailed,
        );
      },
    );
  }
}

extension on WidgetRef {
  void invalidateSelf(AsyncValue<Object?> _) {
    invalidate(liveSummaryProvider);
    invalidate(liveFeedProvider);
    invalidate(smsProvider);
    invalidate(campaignListProvider);
    invalidate(voicemailListProvider);
  }
}

class NotConnectedNotice extends StatelessWidget {
  const NotConnectedNotice({super.key});
  @override
  Widget build(BuildContext context) => const _Notice(
        icon: Icons.cloud_off_outlined,
        text:
            'Live data is not connected. Build the web app with --dart-define=POWERLINE_API_URL=<your powerline-api URL> (see powerline-api/README.md).',
        color: PowerlineColors.stateRinging,
      );
}

class EmptyNote extends StatelessWidget {
  final String text;
  const EmptyNote(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: const TextStyle(color: PowerlineColors.textSecondary),
        ),
      );
}

class _Notice extends StatelessWidget {
  final IconData icon;
  final String text;
  final Color? color;
  final Widget? action;
  const _Notice(
      {required this.icon, required this.text, this.color, this.action});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Icon(icon, color: color ?? PowerlineColors.textSecondary),
            const SizedBox(width: 12),
            Expanded(child: Text(text)),
            if (action != null) ...[const SizedBox(width: 12), action!],
          ],
        ),
      );
}

Color outcomeColor(LiveCall c) {
  if (c.abandoned) return PowerlineColors.stateFailed;
  if (c.machine) return PowerlineColors.stateVoicemail;
  return switch (c.status) {
    'completed' => c.duration > 0
        ? PowerlineColors.stateConnected
        : PowerlineColors.textSecondary,
    'in-progress' => PowerlineColors.stateConnected,
    'ringing' || 'queued' || 'initiated' => PowerlineColors.stateRinging,
    'no-answer' || 'busy' => PowerlineColors.stateRinging,
    _ => PowerlineColors.stateFailed,
  };
}

class OutcomeChip extends StatelessWidget {
  final LiveCall call;
  const OutcomeChip(this.call, {super.key});
  @override
  Widget build(BuildContext context) {
    final color = outcomeColor(call);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        call.outcome,
        style:
            TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w700),
      ),
    );
  }
}

IconData feedIcon(String kind) => switch (kind) {
      'answered' => Icons.call,
      'ended' => Icons.call_end,
      'no_answer' => Icons.phone_missed,
      'missed' => Icons.phone_missed,
      'machine' => Icons.voicemail,
      'abandoned' => Icons.warning_amber,
      'dial' => Icons.dialer_sip_outlined,
      'sms_out' => Icons.send,
      'sms_in' => Icons.sms_outlined,
      'sms_failed' || 'error' => Icons.error_outline,
      'sms_skip' => Icons.do_not_disturb_on_outlined,
      'opt_out' || 'dnc' => Icons.block,
      'opt_in' => Icons.check_circle_outline,
      'disposition' => Icons.task_alt,
      'campaign' => Icons.campaign_outlined,
      'agent' => Icons.headset_mic_outlined,
      'may_summary' => Icons.record_voice_over_outlined,
      _ => Icons.circle_outlined,
    };

Color feedColor(String kind) => switch (kind) {
      'answered' || 'opt_in' || 'disposition' => PowerlineColors.stateConnected,
      'abandoned' ||
      'sms_failed' ||
      'error' ||
      'opt_out' ||
      'dnc' =>
        PowerlineColors.stateFailed,
      'missed' || 'no_answer' || 'sms_skip' => PowerlineColors.stateRinging,
      'machine' || 'may_summary' => PowerlineColors.stateVoicemail,
      _ => PowerlineColors.cobalt,
    };

class FeedList extends StatelessWidget {
  final List<FeedEvent> events;
  final int max;
  const FeedList(this.events, {super.key, this.max = 40});
  @override
  Widget build(BuildContext context) {
    if (events.isEmpty) {
      return const EmptyNote(
          'Nothing yet today. Calls, texts and dialer activity show up here as they happen.');
    }
    return Column(
      children: [
        for (final e in events.take(max))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(feedIcon(e.kind), size: 16, color: feedColor(e.kind)),
                const SizedBox(width: 10),
                Expanded(
                    child: Text(e.text, style: const TextStyle(fontSize: 13))),
                const SizedBox(width: 8),
                Text(
                  DateFormat.jms().format(e.at),
                  style: const TextStyle(
                    fontSize: 11,
                    color: PowerlineColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class HourlyBars extends StatelessWidget {
  final List<int> values;
  const HourlyBars(this.values, {super.key});
  @override
  Widget build(BuildContext context) {
    final max = values.fold<int>(0, (a, b) => b > a ? b : a);
    return SizedBox(
      height: 120,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var h = 0; h < values.length; h++)
            Expanded(
              child: Tooltip(
                message:
                    '${values[h]} calls at ${h == 0 ? 12 : (h > 12 ? h - 12 : h)}${h < 12 ? 'am' : 'pm'}',
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Container(
                      margin: const EdgeInsets.symmetric(horizontal: 1.5),
                      height: max == 0 ? 2 : 2 + 92 * values[h] / max,
                      decoration: BoxDecoration(
                        color: values[h] == 0
                            ? PowerlineColors.border
                            : PowerlineColors.cobalt,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      h % 6 == 0
                          ? '${h == 0 ? 12 : (h > 12 ? h - 12 : h)}${h < 12 ? 'a' : 'p'}'
                          : '',
                      style: const TextStyle(
                        fontSize: 9,
                        color: PowerlineColors.textSecondary,
                      ),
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
