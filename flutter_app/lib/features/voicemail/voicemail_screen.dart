/// Voicemails recorded by the Twilio Functions, with Twilio's transcription.
library;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/theme.dart';
import '../../engines/live/live_models.dart';
import '../../engines/live/live_providers.dart';
import '../../providers.dart';
import '../live/live_widgets.dart';

class VoicemailScreen extends ConsumerStatefulWidget {
  const VoicemailScreen({super.key});
  @override
  ConsumerState<VoicemailScreen> createState() => _VoicemailScreenState();
}

class _VoicemailScreenState extends ConsumerState<VoicemailScreen> {
  AudioPlayer? _player;
  String? playing;

  @override
  void dispose() {
    _player?.dispose();
    super.dispose();
  }

  Future<void> _toggle(LiveVoicemail vm) async {
    final p = _player ??= AudioPlayer()
      ..onPlayerComplete.listen((_) {
        if (mounted) setState(() => playing = null);
      });
    if (playing == vm.sid) {
      await p.stop();
      setState(() => playing = null);
      return;
    }
    setState(() => playing = vm.sid);
    try {
      await p.play(UrlSource(vm.audioUrl));
    } catch (e) {
      if (!mounted) return;
      setState(() => playing = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not play this voicemail: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = ref.watch(voicemailListProvider);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text(
          'Voicemail',
          style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 4),
        const Text(
          'Messages callers left on the main line in the last 60 days.',
          style: TextStyle(color: PowerlineColors.textSecondary),
        ),
        const SizedBox(height: 12),
        LiveAsync<List<LiveVoicemail>>(
          value: list,
          isEmpty: (v) => v.isEmpty,
          emptyText: 'No voicemails yet.',
          builder: (vms) => Column(
            children: [
              for (final vm in vms)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            IconButton.filledTonal(
                              tooltip: playing == vm.sid ? 'Stop' : 'Play',
                              onPressed: () => _toggle(vm),
                              icon: Icon(
                                playing == vm.sid
                                    ? Icons.stop
                                    : Icons.play_arrow,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    fmtPhone(vm.from),
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w600),
                                  ),
                                  Text(
                                    '${fmtWhen(vm.at.toLocal())} · ${formatDuration(vm.duration)}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: PowerlineColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (vm.from != null) ...[
                              IconButton(
                                tooltip: 'Call back',
                                icon: const Icon(Icons.call_outlined),
                                onPressed: () => ref
                                    .read(callSessionProvider.notifier)
                                    .placeLiveCall(vm.from!),
                              ),
                              IconButton(
                                tooltip: 'Text',
                                icon: const Icon(Icons.sms_outlined),
                                onPressed: () => context.go(
                                  '/messages?to=${Uri.encodeComponent(vm.from!)}',
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          vm.transcript ??
                              'No transcript yet. Twilio adds it a minute or two after the call.',
                          style: TextStyle(
                            color: vm.transcript == null
                                ? PowerlineColors.textSecondary
                                : PowerlineColors.textPrimary,
                            fontStyle: vm.transcript == null
                                ? FontStyle.italic
                                : FontStyle.normal,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
