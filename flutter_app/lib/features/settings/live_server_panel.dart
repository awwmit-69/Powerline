/// Settings > Server: connection to the PowerLine API, caller ID, the
/// missed-call text and the Do-Not-Contact list, all read from the server.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/theme.dart';
import '../../engines/live/live_providers.dart';
import '../live/live_widgets.dart';

final serverSettingsProvider =
    FutureProvider.autoDispose<Map<String, dynamic>>((ref) async {
  final r = await ref.watch(powerlineApiProvider).get('/api/settings');
  if (!r.ok) throw LiveDataException(r.status, r.error ?? 'error');
  return r.map;
});

final suppressionProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final r = await ref.watch(powerlineApiProvider).get('/api/suppression');
  if (!r.ok) throw LiveDataException(r.status, r.error ?? 'error');
  return [
    for (final i in (r.map['items'] as List? ?? const []))
      Map<String, dynamic>.from(i as Map),
  ];
});

class LiveServerPanel extends ConsumerWidget {
  const LiveServerPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final api = ref.watch(powerlineApiProvider);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text(
          'Server and texting',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        Text(
          api.configured
              ? 'Connected to ${api.baseUrl}'
              : 'This build has no PowerLine server address (POWERLINE_API_URL).',
          style: const TextStyle(
            fontSize: 11,
            color: PowerlineColors.textSecondary,
          ),
        ),
        const SizedBox(height: 12),
        LivePanel(
          title: 'Sending',
          child: LiveAsync<Map<String, dynamic>>(
            value: ref.watch(serverSettingsProvider),
            builder: (s) => _SendingSettings(settings: s),
          ),
        ),
        const SizedBox(height: 12),
        LivePanel(
          title: 'Do-Not-Contact list',
          child: LiveAsync<List<Map<String, dynamic>>>(
            value: ref.watch(suppressionProvider),
            builder: (items) => _SuppressionList(items: items),
          ),
        ),
      ],
    );
  }
}

class _SendingSettings extends ConsumerStatefulWidget {
  final Map<String, dynamic> settings;
  const _SendingSettings({required this.settings});

  @override
  ConsumerState<_SendingSettings> createState() => _SendingSettingsState();
}

class _SendingSettingsState extends ConsumerState<_SendingSettings> {
  late final TextEditingController _missed = TextEditingController(
    text: widget.settings['missed_call_sms'] as String? ?? '',
  );
  bool _saving = false;

  @override
  void dispose() {
    _missed.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final r = await ref
        .read(powerlineApiProvider)
        .put('/api/settings', {'missed_call_sms': _missed.text.trim()});
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          r.ok ? 'Missed-call text saved' : 'Could not save: ${r.error}',
        ),
      ),
    );
    if (r.ok) ref.invalidate(serverSettingsProvider);
  }

  @override
  Widget build(BuildContext context) {
    final callerId = widget.settings['callerId'] as String?;
    final service = widget.settings['a2pMessagingService'] == true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Caller ID: ${callerId == null ? 'not set' : fmtPhone(callerId)}'),
        const SizedBox(height: 4),
        Text(
          service
              ? 'Texts go out through your Messaging Service.'
              : 'Texts go out straight from the caller ID number. '
                  'If that number has no A2P 10DLC registration, carriers block the texts '
                  'and Messages shows error 30034.',
          style: const TextStyle(
            fontSize: 12,
            color: PowerlineColors.textSecondary,
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _missed,
          minLines: 2,
          maxLines: 4,
          maxLength: 600,
          decoration: const InputDecoration(
            labelText: 'Text sent after a missed inbound call',
            helperText: 'Leave empty to send nothing. {company} is replaced '
                'with your company name.',
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Saving' : 'Save'),
          ),
        ),
      ],
    );
  }
}

class _SuppressionList extends ConsumerStatefulWidget {
  final List<Map<String, dynamic>> items;
  const _SuppressionList({required this.items});

  @override
  ConsumerState<_SuppressionList> createState() => _SuppressionListState();
}

class _SuppressionListState extends ConsumerState<_SuppressionList> {
  final _phone = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final phone = _phone.text.trim();
    if (phone.isEmpty) return;
    final r = await ref.read(powerlineApiProvider).post(
      '/api/suppression',
      {'phone': phone, 'channel': 'all', 'reason': 'added by hand'},
    );
    if (!mounted) return;
    if (r.ok) {
      _phone.clear();
      ref.invalidate(suppressionProvider);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            r.error == 'bad_number'
                ? 'That is not a valid US number'
                : 'Could not add: ${r.error}',
          ),
        ),
      );
    }
  }

  Future<void> _remove(Map<String, dynamic> item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Remove ${fmtPhone(item['phone'] as String?)}?'),
        content: const Text(
          'Only remove a number if the person asked to be contacted again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final r = await ref.read(powerlineApiProvider).delete(
      '/api/suppression',
      {'phone': item['phone'], 'channel': item['channel']},
    );
    if (r.ok) ref.invalidate(suppressionProvider);
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.replaceAll(RegExp(r'\D'), '');
    final shown = widget.items
        .where((i) => q.isEmpty || '${i['phone']}'.contains(q))
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _phone,
                decoration: const InputDecoration(
                  labelText: 'Add a number',
                  isDense: true,
                ),
                onSubmitted: (_) => _add(),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(onPressed: _add, child: const Text('Add')),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          decoration: const InputDecoration(
            labelText: 'Search',
            isDense: true,
            prefixIcon: Icon(Icons.search, size: 18),
          ),
          onChanged: (v) => setState(() => _query = v),
        ),
        const SizedBox(height: 8),
        Text(
          '${widget.items.length} numbers. STOP replies, "do not call" '
          'dispositions and the opt-out key on abandoned calls add numbers here '
          'automatically.',
          style: const TextStyle(
            fontSize: 11,
            color: PowerlineColors.textSecondary,
          ),
        ),
        if (shown.isEmpty)
          const EmptyNote('No numbers on the list.')
        else
          for (final i in shown.take(200))
            ListTile(
              dense: true,
              title: Text(fmtPhone(i['phone'] as String?)),
              subtitle: Text(
                '${i['channel']} · ${i['reason'] ?? ''} · '
                '${fmtWhen(DateTime.tryParse('${i['at']}'))}',
              ),
              trailing: IconButton(
                tooltip: 'Remove',
                icon: const Icon(Icons.close, size: 18),
                onPressed: () => _remove(i),
              ),
            ),
      ],
    );
  }
}
