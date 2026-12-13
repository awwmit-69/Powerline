/// Predictive dialer: campaigns, list upload with list-level consent
/// attestation, live stats, and the agent console (seat, ready, dispositions).
library;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/theme.dart';
import '../../engines/live/live_models.dart';
import '../../engines/live/live_providers.dart';
import '../live/live_widgets.dart';
import 'lead_csv.dart';

const _verticals = {
  'bath': 'Bath remodel',
  'windows': 'Windows',
  'roofing': 'Roofing',
  'solar': 'Solar',
  'hvac': 'HVAC',
  'insurance': 'Insurance',
  'general': 'General',
};

String apiErrorText(Map<String, dynamic> m,
        [String fallback = 'That did not work.']) =>
    switch (m['error']) {
      'no_leads' => 'Upload a list before starting.',
      'twilio_not_configured' =>
        'Twilio is not set up on the dialer server yet.',
      'may_not_configured' => 'May is not connected on the dialer server yet.',
      'attestation_required' =>
        'Confirm where and when this list gave consent.',
      'running' => 'Stop the campaign first.',
      'name_required' => 'Give the campaign a name.',
      _ => (m['message'] as String?) ?? fallback,
    };

class CampaignsScreen extends ConsumerWidget {
  const CampaignsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final campaigns = ref.watch(campaignListProvider);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Campaigns',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
              ),
            ),
            FilledButton.icon(
              onPressed: () => showDialog(
                context: context,
                builder: (_) => const CampaignEditor(),
              ),
              icon: const Icon(Icons.add),
              label: const Text('New campaign'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        LiveAsync<List<LiveCampaign>>(
          value: campaigns,
          builder: (list) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AgentConsole(campaigns: list),
              const SizedBox(height: 12),
              if (list.isEmpty)
                const EmptyNote(
                  'No campaigns yet. Create one, upload your homeowner list and press Start.',
                ),
              for (final c in list) CampaignCard(c),
            ],
          ),
        ),
      ],
    );
  }
}

class CampaignCard extends ConsumerWidget {
  final LiveCampaign c;
  const CampaignCard(this.c, {super.key});

  Future<void> _act(BuildContext context, WidgetRef ref, String action) async {
    final r = await ref
        .read(powerlineApiProvider)
        .post('/api/campaigns/${c.id}/$action');
    ref.invalidate(campaignListProvider);
    if (!r.ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(apiErrorText(r.map))),
      );
    }
  }

  Future<void> _upload(BuildContext context, WidgetRef ref) async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'CSV', extensions: ['csv']),
      ],
    );
    if (file == null) return;
    final parsed = parseLeadCsv(await file.readAsString());
    if (!context.mounted) return;
    if (parsed.phoneColumn == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No phone column found. Name a column "phone".'),
        ),
      );
      return;
    }
    final api = ref.read(powerlineApiProvider);
    var added = 0, dupes = 0, invalid = 0, suppressed = 0;
    String? failed;
    for (var i = 0; i < parsed.leads.length; i += 1000) {
      final chunk = parsed.leads.sublist(
        i,
        (i + 1000).clamp(0, parsed.leads.length),
      );
      final r =
          await api.post('/api/campaigns/${c.id}/leads', {'leads': chunk});
      if (!r.ok) {
        failed = apiErrorText(r.map, 'Upload failed');
        break;
      }
      added += (r.map['added'] as num? ?? 0).toInt();
      dupes += (r.map['duplicates'] as num? ?? 0).toInt();
      invalid += (r.map['invalid'] as num? ?? 0).toInt();
      suppressed += (r.map['suppressed'] as num? ?? 0).toInt();
    }
    ref.invalidate(campaignListProvider);
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(failed == null ? 'List uploaded' : 'Upload stopped'),
        content: Text(
          [
            if (failed != null) failed,
            '$added new leads added from ${file.name}.',
            if (dupes > 0) '$dupes were already in this campaign.',
            if (invalid + parsed.skipped > 0)
              '${invalid + parsed.skipped} rows had no valid US phone number.',
            if (suppressed > 0)
              '$suppressed are on your Do-Not-Call list and will not be dialed.',
          ].join('\n'),
        ),
        actions: [
          FilledButton(
              onPressed: () => Navigator.pop(d), child: const Text('OK')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = c.stats;
    final statusColor = switch (c.status) {
      'running' => PowerlineColors.stateConnected,
      'paused' => PowerlineColors.stateRinging,
      _ => PowerlineColors.textSecondary,
    };
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.circle, size: 10, color: statusColor),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    c.name,
                    style: const TextStyle(
                        fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                ),
                Text(
                  '${c.status.toUpperCase()} · ${c.usesMay ? 'May answers' : 'Agents answer'} · ${c.mode}',
                  style: const TextStyle(
                      fontSize: 12, color: PowerlineColors.textSecondary),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${_verticals[c.vertical] ?? c.vertical} · calls ${c.callHours.replaceAll('-', ':00 to ')}:00 in each lead\'s time zone · '
              'list consent: ${c.consentSource ?? 'not recorded'}${c.consentDate == null ? '' : ' (${c.consentDate})'}',
              style: const TextStyle(
                  fontSize: 12, color: PowerlineColors.textSecondary),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 18,
              runSpacing: 8,
              children: [
                _Stat('Leads', '${s.leads}'),
                _Stat('Left to dial', '${s.remaining}'),
                _Stat('Dialed', '${s.dialed}'),
                _Stat('Answered', '${s.humanAnswered}'),
                _Stat('Voicemail machine', '${s.machine}'),
                _Stat(
                  'Abandoned',
                  '${s.abandoned} (${s.abandonPct.toStringAsFixed(1)}%)',
                  color: s.abandonPct > c.maxAbandonPct
                      ? PowerlineColors.stateFailed
                      : null,
                ),
                _Stat('Ringing now', '${s.ringing}'),
                _Stat('Talking now', '${s.talking}'),
                if (!c.usesMay) _Stat('Agents ready', '${s.readyAgents}'),
                if (c.mode == 'predictive' && !c.usesMay)
                  _Stat('Dial ratio', c.dialRatio.toStringAsFixed(1)),
                _Stat('Talk time', formatDuration(s.talkSeconds)),
              ],
            ),
            if (s.leads > 0) ...[
              const SizedBox(height: 10),
              LinearProgressIndicator(
                value: 1 - s.remaining / s.leads,
                minHeight: 5,
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (!c.running)
                  FilledButton.icon(
                    onPressed: () => _act(context, ref, 'start'),
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Start'),
                  ),
                if (c.running)
                  FilledButton.tonalIcon(
                    onPressed: () => _act(context, ref, 'pause'),
                    icon: const Icon(Icons.pause),
                    label: const Text('Pause'),
                  ),
                if (c.status != 'stopped' && c.status != 'draft')
                  OutlinedButton.icon(
                    onPressed: () => _act(context, ref, 'stop'),
                    icon: const Icon(Icons.stop),
                    label: const Text('Stop'),
                  ),
                OutlinedButton.icon(
                  onPressed: () => _upload(context, ref),
                  icon: const Icon(Icons.upload_file),
                  label: const Text('Upload list (CSV)'),
                ),
                OutlinedButton.icon(
                  onPressed: () => showDialog(
                    context: context,
                    builder: (_) => CampaignEditor(existing: c),
                  ),
                  icon: const Icon(Icons.tune),
                  label: const Text('Settings'),
                ),
                OutlinedButton.icon(
                  onPressed: () => showDialog(
                    context: context,
                    builder: (_) => LeadsDialog(c),
                  ),
                  icon: const Icon(Icons.list_alt),
                  label: const Text('Leads'),
                ),
                TextButton(
                  onPressed: () => _act(context, ref, 'reset-leads'),
                  child: const Text('Redial unanswered'),
                ),
                if (!c.running)
                  TextButton(
                    onPressed: () async {
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (d) => AlertDialog(
                          title: Text('Delete "${c.name}"?'),
                          content: const Text(
                            'This removes the campaign and its leads. Call history stays in Twilio.',
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(d, false),
                              child: const Text('Cancel'),
                            ),
                            FilledButton(
                              onPressed: () => Navigator.pop(d, true),
                              child: const Text('Delete'),
                            ),
                          ],
                        ),
                      );
                      if (ok != true) return;
                      final r = await ref
                          .read(powerlineApiProvider)
                          .delete('/api/campaigns/${c.id}');
                      ref.invalidate(campaignListProvider);
                      if (!r.ok && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(apiErrorText(r.map))),
                        );
                      }
                    },
                    child: const Text('Delete'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  final String label, value;
  final Color? color;
  const _Stat(this.label, this.value, {this.color});
  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: TextStyle(
                fontSize: 18, fontWeight: FontWeight.w800, color: color),
          ),
          Text(
            label,
            style: const TextStyle(
                fontSize: 11, color: PowerlineColors.textSecondary),
          ),
        ],
      );
}

/// Create or edit a campaign. New campaigns record where and when the whole
/// list gave consent, once, instead of per lead.
class CampaignEditor extends ConsumerStatefulWidget {
  final LiveCampaign? existing;
  const CampaignEditor({super.key, this.existing});
  @override
  ConsumerState<CampaignEditor> createState() => _CampaignEditorState();
}

class _CampaignEditorState extends ConsumerState<CampaignEditor> {
  late final name = TextEditingController(text: widget.existing?.name ?? '');
  late final consentSource = TextEditingController();
  late final noAnswer =
      TextEditingController(text: widget.existing?.smsNoAnswer ?? '');
  late final afterCall =
      TextEditingController(text: widget.existing?.smsAfterCall ?? '');
  late String vertical = widget.existing?.vertical ?? 'bath';
  late String route = widget.existing?.route ?? 'agents';
  late String mode = widget.existing?.mode ?? 'predictive';
  late double ratio = widget.existing?.dialRatio ?? 2;
  late double maxAbandon = widget.existing?.maxAbandonPct ?? 3;
  late int maxLines = widget.existing?.maxLines ?? 10;
  late int attempts = widget.existing?.maxAttempts ?? 3;
  late int retry = widget.existing?.retryMinutes ?? 120;
  late RangeValues hours = _hours(widget.existing?.callHours ?? '9-20');
  DateTime? consentDate;
  bool attest = false;
  bool saving = false;
  String? error;

  static RangeValues _hours(String s) {
    final p = s.split('-').map((x) => double.tryParse(x) ?? 9).toList();
    return RangeValues(p.first.clamp(8, 21), p.last.clamp(8, 21));
  }

  bool get isNew => widget.existing == null;

  Future<void> _save() async {
    setState(() {
      saving = true;
      error = null;
    });
    final body = <String, Object?>{
      'name': name.text.trim(),
      'vertical': vertical,
      'route': route,
      'mode': mode,
      'dialRatio': ratio,
      'maxRatio': (ratio + 2).clamp(1, 8),
      'maxAbandonPct': maxAbandon,
      'maxLines': maxLines,
      'maxAttempts': attempts,
      'retryMinutes': retry,
      'callHours': '${hours.start.round()}-${hours.end.round()}',
      'smsNoAnswer': noAnswer.text.trim(),
      'smsAfterCall': afterCall.text.trim(),
      if (isNew) ...{
        'consentSource': consentSource.text.trim(),
        'consentDate': consentDate == null
            ? ''
            : '${consentDate!.year.toString().padLeft(4, '0')}-${consentDate!.month.toString().padLeft(2, '0')}-${consentDate!.day.toString().padLeft(2, '0')}',
        'attest': attest,
      },
    };
    final api = ref.read(powerlineApiProvider);
    final r = isNew
        ? await api.post('/api/campaigns', body)
        : await api.patch('/api/campaigns/${widget.existing!.id}', body);
    if (!mounted) return;
    if (r.ok) {
      ref.invalidate(campaignListProvider);
      Navigator.pop(context);
    } else {
      setState(() {
        saving = false;
        error = apiErrorText(r.map);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final canSave = name.text.trim().length >= 2 &&
        (!isNew ||
            (attest &&
                consentDate != null &&
                consentSource.text.trim().length >= 3));
    return AlertDialog(
      title: Text(isNew ? 'New campaign' : 'Campaign settings'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                decoration: const InputDecoration(labelText: 'Campaign name'),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: vertical,
                decoration: const InputDecoration(labelText: 'Offer'),
                items: [
                  for (final e in _verticals.entries)
                    DropdownMenuItem(value: e.key, child: Text(e.value)),
                ],
                onChanged: (v) => setState(() => vertical = v ?? 'general'),
              ),
              const SizedBox(height: 12),
              const Text('Who talks to people who answer'),
              const SizedBox(height: 6),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'agents', label: Text('My agents')),
                  ButtonSegment(value: 'may', label: Text('May')),
                ],
                selected: {route},
                onSelectionChanged: (v) => setState(() => route = v.first),
              ),
              if (route == 'agents') ...[
                const SizedBox(height: 12),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(
                        value: 'predictive', label: Text('Predictive')),
                    ButtonSegment(
                        value: 'power', label: Text('Power (1 per agent)')),
                  ],
                  selected: {mode == 'preview' ? 'power' : mode},
                  onSelectionChanged: (v) => setState(() => mode = v.first),
                ),
                if (mode == 'predictive') ...[
                  const SizedBox(height: 8),
                  Text(
                      'Starting lines per ready agent: ${ratio.toStringAsFixed(1)} (adjusts itself to keep abandons low)'),
                  Slider(
                    value: ratio,
                    min: 1,
                    max: 4,
                    divisions: 12,
                    onChanged: (v) => setState(() => ratio = v),
                  ),
                  Text(
                      'Most abandoned calls allowed: ${maxAbandon.toStringAsFixed(1)}% (the FTC limit is 3%)'),
                  Slider(
                    value: maxAbandon,
                    min: 0.5,
                    max: 3,
                    divisions: 5,
                    onChanged: (v) => setState(() => maxAbandon = v),
                  ),
                ],
              ],
              const SizedBox(height: 8),
              Text('Most lines at once: $maxLines'),
              Slider(
                value: maxLines.toDouble(),
                min: 1,
                max: 50,
                divisions: 49,
                onChanged: (v) => setState(() => maxLines = v.round()),
              ),
              Text(
                  'Calling hours (lead\'s local time): ${hours.start.round()}:00 to ${hours.end.round()}:00'),
              RangeSlider(
                values: hours,
                min: 8,
                max: 21,
                divisions: 13,
                onChanged: (v) => setState(() => hours = v),
              ),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      initialValue: attempts,
                      decoration:
                          const InputDecoration(labelText: 'Tries per lead'),
                      items: [
                        for (var i = 1; i <= 6; i++)
                          DropdownMenuItem(value: i, child: Text('$i')),
                      ],
                      onChanged: (v) => setState(() => attempts = v ?? 3),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      initialValue: [30, 60, 120, 240, 1440].contains(retry)
                          ? retry
                          : 120,
                      decoration: const InputDecoration(
                          labelText: 'Wait before retrying'),
                      items: const [
                        DropdownMenuItem(value: 30, child: Text('30 minutes')),
                        DropdownMenuItem(value: 60, child: Text('1 hour')),
                        DropdownMenuItem(value: 120, child: Text('2 hours')),
                        DropdownMenuItem(value: 240, child: Text('4 hours')),
                        DropdownMenuItem(value: 1440, child: Text('Next day')),
                      ],
                      onChanged: (v) => setState(() => retry = v ?? 120),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: noAnswer,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText:
                      'Auto-text after the last unanswered try (blank = off)',
                  hintText:
                      'Hi {first_name}, {company} tried to reach you about your quote. Reply here or call {number}. Reply STOP to opt out.',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: afterCall,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Auto-text after a connected call (blank = off)',
                  hintText:
                      'Thanks for talking with {company}, {first_name}. Reply STOP to opt out.',
                ),
              ),
              if (isNew) ...[
                const Divider(height: 28),
                const Text(
                  'List consent',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Recorded once for the whole list instead of on every lead.',
                  style: TextStyle(
                      fontSize: 12, color: PowerlineColors.textSecondary),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: consentSource,
                  decoration: const InputDecoration(
                    labelText: 'Where the list came from',
                    hintText: 'e.g. web quote form on azdglobal.com',
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  icon: const Icon(Icons.event),
                  label: Text(
                    consentDate == null
                        ? 'Date consent was collected'
                        : 'Consent collected ${consentDate!.month}/${consentDate!.day}/${consentDate!.year}',
                  ),
                  onPressed: () async {
                    final d = await showDatePicker(
                      context: context,
                      firstDate: DateTime(2015),
                      lastDate: DateTime.now(),
                      initialDate: consentDate ?? DateTime.now(),
                    );
                    if (d != null) setState(() => consentDate = d);
                  },
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: attest,
                  onChanged: (v) => setState(() => attest = v ?? false),
                  title: const Text(
                    'Everyone on lists I upload to this campaign gave consent to be called and texted by us.',
                  ),
                ),
              ],
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(error!,
                      style:
                          const TextStyle(color: PowerlineColors.stateFailed)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        FilledButton(
          onPressed: canSave && !saving ? _save : null,
          child: Text(isNew ? 'Create' : 'Save'),
        ),
      ],
    );
  }
}

class LeadsDialog extends ConsumerStatefulWidget {
  final LiveCampaign c;
  const LeadsDialog(this.c, {super.key});
  @override
  ConsumerState<LeadsDialog> createState() => _LeadsDialogState();
}

class _LeadsDialogState extends ConsumerState<LeadsDialog> {
  String status = '';
  Future<List<Map<String, dynamic>>>? future;

  Future<List<Map<String, dynamic>>> _load() async {
    final q = status.isEmpty ? '' : '?status=$status';
    final r = await ref
        .read(powerlineApiProvider)
        .get('/api/campaigns/${widget.c.id}/leads$q');
    if (!r.ok) {
      throw LiveDataException(r.status, r.error ?? 'Could not load leads');
    }
    return [
      for (final l in (r.map['leads'] as List? ?? const []))
        Map<String, dynamic>.from(l as Map),
    ];
  }

  @override
  Widget build(BuildContext context) {
    future ??= _load();
    return AlertDialog(
      title: Text('Leads in ${widget.c.name}'),
      content: SizedBox(
        width: 640,
        height: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 6,
              children: [
                for (final s in [
                  '',
                  'pending',
                  'no_answer',
                  'machine',
                  'completed',
                  'booked',
                  'abandoned',
                  'dnc',
                ])
                  ChoiceChip(
                    label: Text(s.isEmpty ? 'All' : s.replaceAll('_', ' ')),
                    selected: status == s,
                    onSelected: (_) => setState(() {
                      status = s;
                      future = _load();
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: FutureBuilder<List<Map<String, dynamic>>>(
                future: future,
                builder: (context, snap) {
                  if (snap.hasError) return EmptyNote('${snap.error}');
                  if (!snap.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final leads = snap.data!;
                  if (leads.isEmpty) return const EmptyNote('No leads here.');
                  return ListView(
                    children: [
                      for (final l in leads)
                        ListTile(
                          dense: true,
                          title: Text(
                            [l['first_name'], l['last_name']]
                                    .whereType<String>()
                                    .join(' ')
                                    .trim()
                                    .isEmpty
                                ? fmtPhone(l['phone'] as String?)
                                : [l['first_name'], l['last_name']]
                                    .whereType<String>()
                                    .join(' '),
                          ),
                          subtitle: Text(
                            [
                              fmtPhone(l['phone'] as String?),
                              if (l['zip'] != null) '${l['zip']}',
                              'tries ${l['attempts'] ?? 0}',
                              if (l['disposition'] != null)
                                '${l['disposition']}',
                            ].join(' · '),
                          ),
                          trailing: Text('${l['status']}'.replaceAll('_', ' ')),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close')),
      ],
    );
  }
}

/// The signed-in agent's console for agent-routed campaigns.
class AgentConsole extends ConsumerStatefulWidget {
  final List<LiveCampaign> campaigns;
  const AgentConsole({super.key, required this.campaigns});
  @override
  ConsumerState<AgentConsole> createState() => _AgentConsoleState();
}

class _AgentConsoleState extends ConsumerState<AgentConsole> {
  String? campaignId;
  bool busy = false;

  Future<void> _run(Future<String?> Function() f) async {
    setState(() => busy = true);
    final err = await f();
    if (!mounted) return;
    setState(() => busy = false);
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final seat = ref.watch(agentSeatProvider);
    final ctrl = ref.read(agentSeatProvider.notifier);
    final agentCampaigns = widget.campaigns
        .where((c) => !c.usesMay && c.status != 'stopped')
        .toList();
    final online = seat.status != 'offline' && seat.seated;
    final lead = seat.lead;
    campaignId ??= seat.campaignId ?? agentCampaigns.firstOrNull?.id;
    if (campaignId != null && agentCampaigns.every((c) => c.id != campaignId)) {
      campaignId = agentCampaigns.firstOrNull?.id;
    }

    return LivePanel(
      title: 'Agent console',
      trailing: Text(
        online
            ? seat.status.replaceAll('_', ' ').toUpperCase()
            : 'NOT ON THE DIALER',
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: switch (seat.status) {
            'ready' => PowerlineColors.stateConnected,
            'on_call' => PowerlineColors.cobalt,
            'wrap' => PowerlineColors.stateRinging,
            _ => PowerlineColors.textSecondary,
          },
        ),
      ),
      child: agentCampaigns.isEmpty
          ? const EmptyNote(
              'Create a campaign that your agents answer to use the dialer.')
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    DropdownButton<String>(
                      value: campaignId,
                      items: [
                        for (final c in agentCampaigns)
                          DropdownMenuItem(value: c.id, child: Text(c.name)),
                      ],
                      onChanged:
                          online ? null : (v) => setState(() => campaignId = v),
                    ),
                    if (!online)
                      FilledButton.icon(
                        onPressed: busy || campaignId == null
                            ? null
                            : () => _run(() => ctrl.join(campaignId!)),
                        icon: const Icon(Icons.headset_mic),
                        label: const Text('Join dialer'),
                      ),
                    if (online && seat.status != 'on_call')
                      FilledButton.icon(
                        onPressed: busy
                            ? null
                            : () => _run(() async {
                                  await ctrl.setReady(seat.status != 'ready');
                                  return null;
                                }),
                        icon: Icon(seat.status == 'ready'
                            ? Icons.pause
                            : Icons.play_arrow),
                        label: Text(seat.status == 'ready'
                            ? 'Pause'
                            : 'Ready for calls'),
                      ),
                    if (online)
                      OutlinedButton.icon(
                        onPressed: busy
                            ? null
                            : () => _run(() async {
                                  await ctrl.leave();
                                  return null;
                                }),
                        icon: const Icon(Icons.logout),
                        label: const Text('Leave dialer'),
                      ),
                  ],
                ),
                if (!online)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text(
                      'Joining opens a call from your browser. Keep your headset on; answered leads are connected to you right away.',
                      style: TextStyle(
                          fontSize: 12, color: PowerlineColors.textSecondary),
                    ),
                  ),
                if (online && lead == null && seat.status == 'ready')
                  const Padding(
                    padding: EdgeInsets.only(top: 10),
                    child: Text(
                        'Dialing. The next person who answers comes straight to you.'),
                  ),
                if (lead != null) ...[
                  const SizedBox(height: 12),
                  _LeadCard(lead: lead, call: seat.call!),
                  const SizedBox(height: 8),
                  const Text('How did it go?'),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final d in const [
                        ('appointment', 'Appointment set', false),
                        ('callback', 'Call back later', false),
                        ('not_interested', 'Not interested', false),
                        ('wrong_number', 'Wrong number', false),
                        ('dnc', 'Do not call', true),
                      ])
                        OutlinedButton(
                          onPressed: busy || seat.callSid == null
                              ? null
                              : () => _run(
                                    () => ctrl.disposition(seat.callSid!, d.$1,
                                        dnc: d.$3),
                                  ),
                          child: Text(d.$2),
                        ),
                    ],
                  ),
                ],
              ],
            ),
    );
  }
}

class _LeadCard extends StatelessWidget {
  final Map<String, dynamic> lead;
  final Map<String, dynamic> call;
  const _LeadCard({required this.lead, required this.call});
  @override
  Widget build(BuildContext context) {
    final name =
        [lead['firstName'], lead['lastName']].whereType<String>().join(' ');
    final phone = call['phone'] as String?;
    final place = [lead['address'], lead['city'], lead['state'], lead['zip']]
        .whereType<String>()
        .join(', ');
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: PowerlineColors.raised,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: PowerlineColors.cobalt),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            name.isEmpty ? fmtPhone(phone) : name,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
          ),
          if (name.isNotEmpty) Text(fmtPhone(phone)),
          if (place.isNotEmpty) Text(place),
          if (call['status'] != null)
            Text(
              'Call ${call['status']}',
              style: const TextStyle(
                  fontSize: 12, color: PowerlineColors.textSecondary),
            ),
        ],
      ),
    );
  }
}
