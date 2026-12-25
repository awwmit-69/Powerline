/// Riverpod wiring: repository, the live Twilio call engine, the active-call
/// session controller and global search.
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'data/local_store.dart';
import 'data/repositories/app_repository.dart';
import 'domain/models/enums.dart';
import 'domain/models/models.dart';
import 'domain/models/models2.dart';
import 'engines/call/call_engine.dart';
import 'engines/call/twilio_call_engine.dart';
import 'engines/handoff/handoff_machine.dart';
import 'package:collection/collection.dart';

final snapshotStoreProvider = Provider<SnapshotStore>(
  (ref) => kIsWeb ? SharedPreferencesSnapshotStore() : FileSnapshotStore(),
);

final appRepositoryProvider = Provider<AppRepository>((ref) {
  final repo = AppRepository(ref.watch(snapshotStoreProvider));
  ref.onDispose(repo.dispose);
  return repo;
});

/// Reactive app state.
final appStateProvider = StreamProvider<AppState>((ref) async* {
  final repo = ref.watch(appRepositoryProvider);
  yield repo.state;
  yield* repo.changes;
});

AppState stateOf(WidgetRef ref) =>
    ref.watch(appStateProvider).valueOrNull ?? const AppState();

// ---- Engines ----
final twilioCallEngineProvider = Provider<TwilioCallEngine>((ref) {
  final engine = TwilioCallEngine();
  ref.onDispose(() => engine.dispose());
  return engine;
});

final allCallEnginesProvider = Provider<List<CallEngine>>(
  (ref) => [ref.watch(twilioCallEngineProvider)],
);

// ---- Active call session ----
class CallSession {
  final ActiveCallSnapshot snapshot;
  final Contact? contact;
  final String? campaignId;
  final HandoffMachine handoff;
  final String notes;
  final String providerId;
  const CallSession({
    required this.snapshot,
    this.contact,
    this.campaignId,
    required this.handoff,
    this.notes = '',
    this.providerId = 'twilio',
  });

  CallSession copyWith({ActiveCallSnapshot? snapshot, String? notes}) =>
      CallSession(
        snapshot: snapshot ?? this.snapshot,
        contact: contact,
        campaignId: campaignId,
        handoff: handoff,
        notes: notes ?? this.notes,
        providerId: providerId,
      );
}

class CallSessionController extends Notifier<CallSession?> {
  StreamSubscription<ActiveCallSnapshot>? _sub;
  CallEngine? _activeEngine;

  StreamSubscription<ActiveCallSnapshot>? _incomingSub;

  @override
  CallSession? build() {
    final twilio = ref.read(twilioCallEngineProvider);
    _incomingSub = twilio.incomingCalls.listen(_onLiveIncoming);
    Future.microtask(twilio.resumeIfSignedIn);
    ref.onDispose(() {
      _sub?.cancel();
      _incomingSub?.cancel();
    });
    return null;
  }

  /// Signs this browser in and registers it to ring for live inbound calls.
  Future<void> goOnline() => ref.read(twilioCallEngineProvider).initialize();

  void _onLiveIncoming(ActiveCallSnapshot snap) {
    final twilio = ref.read(twilioCallEngineProvider);
    if (state != null && !state!.snapshot.state.isTerminal) {
      // Already on a call: decline so the caller rolls to other devices/voicemail.
      twilio.rejectCall(snap.callId);
      return;
    }
    _activeEngine = twilio;
    _attach(
      snap.callId,
      snap.remoteE164,
      CallDirection.inbound,
      providerId: 'twilio',
    );
    _repo.notify('call', 'Incoming call', 'From ${snap.remoteE164}');
  }

  CallEngine get _engine => _activeEngine ?? ref.read(twilioCallEngineProvider);
  AppRepository get _repo => ref.read(appRepositoryProvider);

  Future<void> placeLiveCall(
    String e164, {
    String? fromNumberId,
    String? campaignId,
  }) async {
    if (_repo.isDnc(e164)) {
      _repo.notify('warning', 'Call blocked', '$e164 is on the DNC list.');
      return;
    }
    _activeEngine = ref.read(twilioCallEngineProvider);
    final callId = await _engine.placeCall(e164, fromNumberId: fromNumberId);
    _attach(
      callId,
      e164,
      CallDirection.outbound,
      campaignId: campaignId,
      providerId: 'twilio',
    );
  }

  void _attach(
    String callId,
    String e164,
    CallDirection dir, {
    String? campaignId,
    required String providerId,
  }) {
    final contact = _repo.state.contacts
        .where((c) => c.phones.any((p) => p.e164 == e164))
        .firstOrNull;
    state = CallSession(
      snapshot: ActiveCallSnapshot(
        callId: callId,
        remoteE164: e164,
        direction: dir,
        state: dir == CallDirection.inbound
            ? CallState.ringing
            : CallState.preparing,
        startedAt: DateTime.now(),
      ),
      contact: contact,
      campaignId: campaignId,
      handoff: HandoffMachine(),
      providerId: providerId,
    );
    _sub?.cancel();
    _sub = _engine.callStates.listen((snap) {
      if (state == null || snap.callId != state!.snapshot.callId) return;
      state = state!.copyWith(snapshot: snap);
      if (snap.state.isTerminal) _finalize(snap);
    });
  }

  void _finalize(ActiveCallSnapshot snap) {
    final s = state;
    if (s == null) return;
    final now = DateTime.now();
    final record = CallRecord(
      id: snap.callId,
      direction: snap.direction,
      contactId: s.contact?.id,
      remoteE164: snap.remoteE164,
      powerlineNumberId: _repo.state.numbers.firstOrNull?.id,
      agentKind: AgentKind.human,
      campaignId: s.campaignId,
      startedAt: snap.startedAt,
      answeredAt: snap.connectedAt,
      endedAt: now,
      durationSeconds: snap.connectedAt == null
          ? 0
          : now.difference(snap.connectedAt!).inSeconds,
      disposition: switch (snap.state) {
        CallState.completed =>
          snap.connectedAt != null ? 'contacted' : 'cancelled',
        CallState.busy => 'busy',
        CallState.noAnswer => 'no-answer',
        CallState.voicemail => 'voicemail',
        _ => 'failed',
      },
      notes: s.notes,
      finalState: snap.state,
    );
    _repo.addCall(record);
  }

  // Call controls — delegate to engine.
  Future<void> accept() async => _engine.acceptCall(state!.snapshot.callId);
  Future<void> reject() async => _engine.rejectCall(state!.snapshot.callId);

  /// Declining a live call lets Twilio roll it to May or voicemail.
  Future<void> sendToVoicemail() async =>
      _engine.rejectCall(state!.snapshot.callId);

  Future<void> end() async => _engine.endCall(state!.snapshot.callId);
  Future<void> hold() async => _engine.hold(state!.snapshot.callId);
  Future<void> resume() async => _engine.resume(state!.snapshot.callId);
  Future<void> toggleMute() async {
    final s = state!.snapshot;
    s.muted ? await _engine.unmute(s.callId) : await _engine.mute(s.callId);
  }

  Future<void> dtmf(String d) async =>
      _engine.sendDtmf(state!.snapshot.callId, d);
  Future<void> transfer(String dest) async =>
      _engine.transfer(state!.snapshot.callId, dest);

  void setNotes(String notes) => state = state?.copyWith(notes: notes);

  void recordHandoff(HandoffKind kind, String reason, String from, String to) {
    final s = state;
    if (s == null) return;
    _repo.addHandoff(
      HandoffEvent(
        id: newId('ho'),
        callRecordId: s.snapshot.callId,
        kind: kind,
        reason: reason,
        fromParty: from,
        toParty: to,
        whisperSummary: s.handoff.whisperSummary,
        createdAt: DateTime.now(),
      ),
    );
  }

  void clear() {
    _sub?.cancel();
    _activeEngine = null;
    state = null;
  }
}

final callSessionProvider =
    NotifierProvider<CallSessionController, CallSession?>(
  CallSessionController.new,
);

// ---- Global search ----
class SearchHit {
  final String category;
  final String title;
  final String subtitle;
  final String route;
  const SearchHit(this.category, this.title, this.subtitle, this.route);
}

List<SearchHit> globalSearch(AppState s, String query) {
  final q = query.toLowerCase().trim();
  if (q.isEmpty) return const [];
  final hits = <SearchHit>[];
  for (final c in s.contacts) {
    if (c.displayName.toLowerCase().contains(q) ||
        c.phones.any((p) => p.e164.contains(q))) {
      hits.add(
        SearchHit('Contact', c.displayName, c.primaryPhone ?? '', '/contacts'),
      );
    }
  }
  for (final co in s.companies) {
    if (co.name.toLowerCase().contains(q)) {
      hits.add(SearchHit('Company', co.name, co.industry ?? '', '/contacts'));
    }
  }
  for (final n in s.numbers) {
    if (n.e164.contains(q) || n.label.toLowerCase().contains(q)) {
      hits.add(SearchHit('Number', n.label, n.e164, '/settings'));
    }
  }
  for (final m in s.messages) {
    if (m.body.toLowerCase().contains(q)) {
      hits.add(
        SearchHit('Message', m.body, m.createdAt.toString(), '/messages'),
      );
    }
  }
  for (final cl in s.calls) {
    if (cl.remoteE164.contains(q)) {
      hits.add(
        SearchHit('Call', cl.remoteE164, cl.disposition ?? '', '/calls'),
      );
    }
  }
  for (final v in s.voicemails) {
    if (v.transcript.toLowerCase().contains(q)) {
      hits.add(
        SearchHit('Voicemail', v.transcript, v.remoteE164, '/voicemail'),
      );
    }
  }
  for (final cp in s.campaigns) {
    if (cp.name.toLowerCase().contains(q)) {
      hits.add(SearchHit('Campaign', cp.name, cp.status.name, '/campaigns'));
    }
  }
  for (final a in s.agents) {
    if (a.name.toLowerCase().contains(q)) {
      hits.add(SearchHit('May', a.name, a.role, '/agents'));
    }
  }
  for (final ap in s.appointments) {
    if (ap.kind.toLowerCase().contains(q) ||
        (ap.address ?? '').toLowerCase().contains(q)) {
      hits.add(
        SearchHit('Appointment', ap.kind, ap.startsAt.toString(), '/campaigns'),
      );
    }
  }
  for (final d in s.deals) {
    if (d.nextAction.toLowerCase().contains(q) ||
        d.notes.toLowerCase().contains(q)) {
      hits.add(SearchHit('Deal', d.nextAction, d.stage.name, '/campaigns'));
    }
  }
  return hits.take(40).toList();
}
