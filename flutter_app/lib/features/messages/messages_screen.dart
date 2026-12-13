/// Text messages from the real Twilio log, grouped by number. Sending goes
/// through powerline-api, which checks STOP opt-outs before every text.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/theme.dart';
import '../../core/util/phone.dart';
import '../../engines/live/live_models.dart';
import '../../engines/live/live_providers.dart';
import '../live/live_widgets.dart';

class SmsThread {
  final String remote;
  final List<SmsMessage> messages; // oldest first
  SmsThread(this.remote, this.messages);
  SmsMessage get last => messages.last;
}

List<SmsThread> groupThreads(List<SmsMessage> all) {
  final by = <String, List<SmsMessage>>{};
  for (final m in all) {
    by.putIfAbsent(m.remote, () => []).add(m);
  }
  final threads = [
    for (final e in by.entries)
      SmsThread(e.key, e.value..sort((a, b) => a.at.compareTo(b.at))),
  ]..sort((a, b) => b.last.at.compareTo(a.last.at));
  return threads;
}

String smsSendError(ApiErrorLike r) => switch (r.code) {
      'opted_out' => 'This number replied STOP, so it cannot be texted.',
      'quiet_hours' => 'It is outside texting hours for this number.',
      'bad_number' => 'That is not a valid US mobile number.',
      'empty' => 'Type a message first.',
      _ => r.message ?? 'The text did not send.',
    };

class ApiErrorLike {
  final String? code;
  final String? message;
  const ApiErrorLike(this.code, this.message);
}

class MessagesScreen extends ConsumerStatefulWidget {
  const MessagesScreen({super.key});
  @override
  ConsumerState<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends ConsumerState<MessagesScreen> {
  String? selected;
  String filter = '';
  bool _readRoute = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_readRoute) return;
    _readRoute = true;
    try {
      final to = GoRouterState.of(context).uri.queryParameters['to'];
      if (to != null && to.isNotEmpty) {
        selected = PhoneNumberUtil.normalize(to) ?? to;
      }
    } catch (_) {
      // Not inside a GoRouter (tests).
    }
  }

  Future<void> _newThread() async {
    final ctrl = TextEditingController();
    final number = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('New text'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(labelText: 'Mobile number'),
          onSubmitted: (v) => Navigator.pop(d, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(d, ctrl.text),
            child: const Text('Start'),
          ),
        ],
      ),
    );
    if (number == null) return;
    final e164 = PhoneNumberUtil.normalize(number);
    if (e164 == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('That is not a valid US number.')),
        );
      }
      return;
    }
    setState(() => selected = e164);
  }

  @override
  Widget build(BuildContext context) {
    final sms = ref.watch(smsProvider);
    final wide = MediaQuery.of(context).size.width >= 900;
    return LiveAsync<List<SmsMessage>>(
      value: sms,
      builder: (all) {
        var threads = groupThreads(all);
        if (filter.isNotEmpty) {
          final f = filter.toLowerCase();
          threads = threads
              .where((t) =>
                  t.remote.contains(f.replaceAll(RegExp(r'\D'), '')) ||
                  t.messages.any((m) => m.body.toLowerCase().contains(f)))
              .toList();
        }
        final current = selected == null
            ? null
            : threads.where((t) => t.remote == selected).firstOrNull ??
                SmsThread(selected!, []);
        final list = _ThreadList(
          threads: threads,
          selected: selected,
          onSelect: (r) => setState(() => selected = r),
          onFilter: (v) => setState(() => filter = v),
          onNew: _newThread,
        );
        if (!wide) {
          if (current == null) return list;
          return _Conversation(
            thread: current,
            onBack: () => setState(() => selected = null),
          );
        }
        return Row(
          children: [
            SizedBox(width: 340, child: list),
            const VerticalDivider(width: 1),
            Expanded(
              child: current == null
                  ? const Center(
                      child:
                          EmptyNote('Pick a conversation or start a new text.'),
                    )
                  : _Conversation(thread: current),
            ),
          ],
        );
      },
    );
  }
}

class _ThreadList extends StatelessWidget {
  final List<SmsThread> threads;
  final String? selected;
  final ValueChanged<String> onSelect;
  final ValueChanged<String> onFilter;
  final VoidCallback onNew;
  const _ThreadList({
    required this.threads,
    required this.selected,
    required this.onSelect,
    required this.onFilter,
    required this.onNew,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Row(
            children: [
              const Expanded(
                child: Text(
                  'Messages',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                ),
              ),
              FilledButton.icon(
                onPressed: onNew,
                icon: const Icon(Icons.edit, size: 16),
                label: const Text('New'),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TextField(
            decoration: const InputDecoration(
              isDense: true,
              prefixIcon: Icon(Icons.search, size: 18),
              hintText: 'Search texts',
            ),
            onChanged: onFilter,
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: threads.isEmpty
              ? const EmptyNote('No texts in the last 30 days.')
              : ListView(
                  children: [
                    for (final t in threads)
                      ListTile(
                        selected: t.remote == selected,
                        leading: CircleAvatar(
                          backgroundColor: PowerlineColors.raised,
                          child: Icon(
                            t.last.inbound ? Icons.sms : Icons.send,
                            size: 16,
                          ),
                        ),
                        title: Text(fmtPhone(t.remote)),
                        subtitle: Text(
                          t.last.body,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: Text(
                          fmtWhen(t.last.at.toLocal()),
                          style: const TextStyle(fontSize: 11),
                        ),
                        onTap: () => onSelect(t.remote),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

class _Conversation extends ConsumerStatefulWidget {
  final SmsThread thread;
  final VoidCallback? onBack;
  const _Conversation({required this.thread, this.onBack});
  @override
  ConsumerState<_Conversation> createState() => _ConversationState();
}

class _ConversationState extends ConsumerState<_Conversation> {
  final composer = TextEditingController();
  bool sending = false;
  String? error;

  @override
  void dispose() {
    composer.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = composer.text.trim();
    if (text.isEmpty || sending) return;
    setState(() {
      sending = true;
      error = null;
    });
    final r = await ref
        .read(powerlineApiProvider)
        .post('/api/sms', {'to': widget.thread.remote, 'body': text});
    if (!mounted) return;
    setState(() {
      sending = false;
      if (r.ok) {
        composer.clear();
      } else {
        error = smsSendError(
          ApiErrorLike(r.map['error'] as String?, r.map['message'] as String?),
        );
      }
    });
    if (r.ok) ref.invalidate(smsProvider);
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.thread;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: PowerlineColors.panel,
          child: ListTile(
            leading: widget.onBack == null
                ? null
                : IconButton(
                    icon: const Icon(Icons.arrow_back),
                    onPressed: widget.onBack,
                  ),
            title: Text(fmtPhone(t.remote)),
            subtitle: Text('${t.messages.length} texts in the last 30 days'),
          ),
        ),
        Expanded(
          child: t.messages.isEmpty
              ? const EmptyNote('No texts with this number yet.')
              : ListView(
                  reverse: true,
                  padding: const EdgeInsets.all(16),
                  children: [
                    for (final m in t.messages.reversed) _Bubble(m),
                  ],
                ),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              error!,
              style: const TextStyle(color: PowerlineColors.stateFailed),
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: composer,
                  minLines: 1,
                  maxLines: 4,
                  decoration: const InputDecoration(hintText: 'Type a text'),
                  onSubmitted: (_) => _send(),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                tooltip: 'Send',
                onPressed: sending ? null : _send,
                icon: sending
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.send),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Bubble extends StatelessWidget {
  final SmsMessage m;
  const _Bubble(this.m);
  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: m.inbound ? Alignment.centerLeft : Alignment.centerRight,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        constraints: const BoxConstraints(maxWidth: 420),
        decoration: BoxDecoration(
          color:
              m.inbound ? PowerlineColors.raised : PowerlineColors.cobaltDeep,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(m.body),
            const SizedBox(height: 4),
            Text(
              [
                fmtWhen(m.at.toLocal()),
                if (!m.inbound) m.status,
                if (m.error != null) m.error!,
              ].join(' · '),
              style: TextStyle(
                fontSize: 10,
                color: m.failed
                    ? PowerlineColors.stateFailed
                    : PowerlineColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
