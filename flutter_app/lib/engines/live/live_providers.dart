/// Riverpod wiring for live data from powerline-api. Every screen that shows
/// numbers reads them from here.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers.dart' show twilioCallEngineProvider;
import '../call/twilio_call_engine.dart';
import 'live_models.dart';
import 'powerline_api.dart';

/// Base URL of the Cloudflare Worker, for example https://powerline-api.example.workers.dev
const powerlineApiUrl = String.fromEnvironment(
  'POWERLINE_API_URL',
  defaultValue: 'https://powerline-live.shahedul.workers.dev',
);

class PowerlineApi {
  final PowerlineApiTransport transport;
  final String baseUrl;
  PowerlineApi(this.transport, this.baseUrl) {
    if (configured) transport.init(baseUrl);
  }

  bool get configured => baseUrl.isNotEmpty && transport.available;

  Future<ApiResult> get(String path) => _send('GET', path);
  Future<ApiResult> post(String path, [Object? body]) =>
      _sendRaw('POST', path, body, true);
  Future<ApiResult> put(String path, Object body) =>
      _sendRaw('PUT', path, body, true);
  Future<ApiResult> patch(String path, Object body) =>
      _sendRaw('PATCH', path, body, true);
  Future<ApiResult> delete(String path, [Object? body]) =>
      _sendRaw('DELETE', path, body, true);

  Future<ApiResult> _send(
    String method,
    String path, [
    Object? body,
  ]) =>
      _sendRaw(method, path, body, false);

  Future<ApiResult> _sendRaw(
    String method,
    String path,
    Object? body,
    bool interactive,
  ) async {
    if (!configured) {
      return const ApiResult(0, {'error': 'not_configured'});
    }
    return transport.send(
      method,
      path,
      jsonBody: body == null ? null : jsonEncode(body),
      interactive: interactive,
    );
  }

  /// Opens the PowerLine sign-in (agent ID + PIN) if this browser has no session.
  Future<bool> signIn() => transport.signIn(TwilioCallEngine.tokenUrl);
}

final powerlineApiProvider = Provider<PowerlineApi>(
  (ref) => PowerlineApi(createPowerlineApiTransport(), powerlineApiUrl),
);

class LiveDataException implements Exception {
  final int status;
  final String message;
  const LiveDataException(this.status, this.message);
  bool get signedOut => status == 401;
  bool get notConfigured => status == 0 && message == 'not_configured';
  @override
  String toString() => message;
}

Future<Map<String, dynamic>> _getJson(PowerlineApi api, String path) async {
  final r = await api.get(path);
  if (!r.ok) {
    throw LiveDataException(
        r.status, r.error ?? 'Request failed (${r.status})');
  }
  return r.map;
}

/// Polls [load] every [every]; keeps polling after errors.
Stream<T> _poll<T>(Ref ref, Duration every, Future<T> Function() load) {
  final controller = StreamController<T>();
  Timer? timer;
  var disposed = false;
  Future<void> run() async {
    try {
      final v = await load();
      if (!disposed) controller.add(v);
    } catch (e, st) {
      if (!disposed) controller.addError(e, st);
    }
    if (!disposed) timer = Timer(every, run);
  }

  run();
  ref.onDispose(() {
    disposed = true;
    timer?.cancel();
    controller.close();
  });
  return controller.stream;
}

final liveSummaryProvider = StreamProvider.autoDispose<LiveSummary>((ref) {
  final api = ref.watch(powerlineApiProvider);
  return _poll(
    ref,
    const Duration(seconds: 5),
    () async => LiveSummary.fromJson(await _getJson(api, '/api/summary')),
  );
});

final liveFeedProvider = StreamProvider.autoDispose<List<FeedEvent>>((ref) {
  final api = ref.watch(powerlineApiProvider);
  var events = <FeedEvent>[];
  return _poll(ref, const Duration(seconds: 3), () async {
    final after = events.isEmpty ? 0 : events.first.id;
    final j = await _getJson(api, '/api/feed?after=$after');
    final fresh = (j['events'] as List? ?? const [])
        .map((e) => FeedEvent.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    events = [...fresh, ...events].take(200).toList();
    return events;
  });
});

final callLogProvider =
    StreamProvider.autoDispose.family<List<LiveCall>, int>((ref, days) {
  final api = ref.watch(powerlineApiProvider);
  return _poll(ref, const Duration(seconds: 15), () async {
    final j = await _getJson(api, '/api/calls?days=$days');
    return (j['calls'] as List? ?? const [])
        .map((e) => LiveCall.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  });
});

final smsProvider = StreamProvider.autoDispose<List<SmsMessage>>((ref) {
  final api = ref.watch(powerlineApiProvider);
  return _poll(ref, const Duration(seconds: 6), () async {
    final j = await _getJson(api, '/api/messages?days=30');
    return (j['messages'] as List? ?? const [])
        .map((e) => SmsMessage.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  });
});

final voicemailListProvider =
    StreamProvider.autoDispose<List<LiveVoicemail>>((ref) {
  final api = ref.watch(powerlineApiProvider);
  return _poll(ref, const Duration(seconds: 20), () async {
    final j = await _getJson(api, '/api/voicemails');
    return (j['voicemails'] as List? ?? const [])
        .map((e) => LiveVoicemail.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  });
});

final campaignListProvider =
    StreamProvider.autoDispose<List<LiveCampaign>>((ref) {
  final api = ref.watch(powerlineApiProvider);
  return _poll(ref, const Duration(seconds: 3), () async {
    final j = await _getJson(api, '/api/campaigns');
    return (j['campaigns'] as List? ?? const [])
        .map((e) => LiveCampaign.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  });
});

/// The signed-in agent's dialer seat: joins the seat conference, sends a
/// heartbeat every 5 seconds and shows the lead the dialer connected.
class AgentSeatController extends Notifier<AgentSeatState> {
  Timer? _timer;
  String? _campaignId;
  String? lastError;

  @override
  AgentSeatState build() {
    ref.onDispose(() => _timer?.cancel());
    return const AgentSeatState();
  }

  PowerlineApi get _api => ref.read(powerlineApiProvider);

  Future<String?> join(String campaignId) async {
    lastError = null;
    try {
      final twilio = ref.read(twilioCallEngineProvider);
      await twilio.initialize();
      await _api.transport.joinSeat(campaignId);
      _campaignId = campaignId;
      await _beat({'status': 'paused', 'campaignId': campaignId});
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 5), (_) => _beat({}));
      return null;
    } catch (e) {
      lastError = e.toString();
      return lastError;
    }
  }

  Future<void> setReady(bool ready) =>
      _beat({'status': ready ? 'ready' : 'paused', 'campaignId': _campaignId});

  Future<String?> disposition(
    String callSid,
    String disposition, {
    bool dnc = false,
  }) async {
    final r = await _api.post('/api/agent/disposition', {
      'callSid': callSid,
      'disposition': disposition,
      'dnc': dnc,
    });
    await _beat({});
    return r.ok ? null : (r.error ?? 'Could not save');
  }

  Future<void> leave() async {
    _timer?.cancel();
    _timer = null;
    _api.transport.leaveSeat();
    await _beat({'status': 'offline', 'campaignId': null});
    _campaignId = null;
  }

  Future<void> _beat(Map<String, Object?> body) async {
    final r = await _api.post('/api/agent', body);
    if (r.ok) state = AgentSeatState.fromJson(r.map);
  }
}

final agentSeatProvider = NotifierProvider<AgentSeatController, AgentSeatState>(
  AgentSeatController.new,
);
