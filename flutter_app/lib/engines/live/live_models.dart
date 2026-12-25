/// Shapes returned by powerline-api. Everything here comes from Twilio or the
/// dialer database; nothing is generated in the app.
library;

DateTime? _date(Object? v) =>
    v is String && v.isNotEmpty ? DateTime.tryParse(v)?.toLocal() : null;
int _int(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
double _num(Object? v) => v is num ? v.toDouble() : double.tryParse('$v') ?? 0;
Map<String, dynamic> _map(Object? v) =>
    v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};
List<Map<String, dynamic>> _list(Object? v) =>
    v is List ? v.map(_map).toList() : const [];

class LiveCall {
  final String sid;
  final String direction; // inbound | outbound
  final String remote;
  final String status;
  final String? answeredBy;
  final DateTime? startedAt;
  final int duration;
  final String? campaignId;
  final String? agentId;
  final String? route;
  final bool abandoned;
  final String? disposition;
  final String? name;

  const LiveCall({
    required this.sid,
    required this.direction,
    required this.remote,
    required this.status,
    this.answeredBy,
    this.startedAt,
    this.duration = 0,
    this.campaignId,
    this.agentId,
    this.route,
    this.abandoned = false,
    this.disposition,
    this.name,
  });

  factory LiveCall.fromJson(Map<String, dynamic> j) => LiveCall(
        sid: '${j['sid']}',
        direction: '${j['direction'] ?? 'outbound'}',
        remote: '${j['remote'] ?? ''}',
        status: '${j['status'] ?? ''}',
        answeredBy: j['answeredBy'] as String?,
        startedAt: _date(j['startedAt']),
        duration: _int(j['duration']),
        campaignId: j['campaignId'] as String?,
        agentId: j['agentId'] as String?,
        route: j['route'] as String?,
        abandoned: j['abandoned'] == true,
        disposition: j['disposition'] as String?,
        name: j['name'] as String?,
      );

  bool get machine => (answeredBy ?? '').startsWith('machine');
  bool get missed =>
      direction == 'inbound' &&
      (status == 'no-answer' || status == 'busy' || status == 'canceled');
  bool get connected =>
      status == 'completed' && duration > 0 && !machine && !abandoned;

  String get outcome {
    if (abandoned) return 'Abandoned';
    if (machine) return 'Voicemail machine';
    return switch (status) {
      'completed' => duration > 0 ? 'Connected' : 'Ended',
      'no-answer' => 'No answer',
      'busy' => 'Busy',
      'failed' => 'Failed',
      'canceled' => 'Canceled',
      'in-progress' => 'Live',
      'ringing' => 'Ringing',
      'queued' || 'initiated' => 'Dialing',
      _ => status,
    };
  }
}

class TodayStats {
  final int total, inbound, outbound, connected, noAnswer, busy, failed;
  final int machine, talkSeconds, missed, smsOut, smsIn, smsFailed;
  const TodayStats({
    this.total = 0,
    this.inbound = 0,
    this.outbound = 0,
    this.connected = 0,
    this.noAnswer = 0,
    this.busy = 0,
    this.failed = 0,
    this.machine = 0,
    this.talkSeconds = 0,
    this.missed = 0,
    this.smsOut = 0,
    this.smsIn = 0,
    this.smsFailed = 0,
  });
  factory TodayStats.fromJson(Map<String, dynamic> j) => TodayStats(
        total: _int(j['total']),
        inbound: _int(j['inbound']),
        outbound: _int(j['outbound']),
        connected: _int(j['connected']),
        noAnswer: _int(j['noAnswer']),
        busy: _int(j['busy']),
        failed: _int(j['failed']),
        machine: _int(j['machine']),
        talkSeconds: _int(j['talkSeconds']),
        missed: _int(j['missed']),
        smsOut: _int(j['smsOut']),
        smsIn: _int(j['smsIn']),
        smsFailed: _int(j['smsFailed']),
      );
}

class AgentLive {
  final String id;
  final String status;
  final String? campaignId;
  final String? callSid;
  const AgentLive(this.id, this.status, this.campaignId, this.callSid);
  factory AgentLive.fromJson(Map<String, dynamic> j) => AgentLive(
        '${j['id']}',
        '${j['status']}',
        j['campaignId'] as String?,
        j['callSid'] as String?,
      );
}

class CampaignStats {
  final int leads, remaining, dialed, humanAnswered, machine, abandoned;
  final int ringing, talking, talkSeconds, readyAgents;
  final double abandonPct;
  final Map<String, int> byStatus;
  const CampaignStats({
    this.leads = 0,
    this.remaining = 0,
    this.dialed = 0,
    this.humanAnswered = 0,
    this.machine = 0,
    this.abandoned = 0,
    this.ringing = 0,
    this.talking = 0,
    this.talkSeconds = 0,
    this.readyAgents = 0,
    this.abandonPct = 0,
    this.byStatus = const {},
  });
  factory CampaignStats.fromJson(Map<String, dynamic> j) => CampaignStats(
        leads: _int(j['leads']),
        remaining: _int(j['remaining']),
        dialed: _int(j['dialed']),
        humanAnswered: _int(j['humanAnswered']),
        machine: _int(j['machine']),
        abandoned: _int(j['abandoned']),
        ringing: _int(j['ringing']),
        talking: _int(j['talking']),
        talkSeconds: _int(j['talkSeconds']),
        readyAgents: _int(j['readyAgents']),
        abandonPct: _num(j['abandonPct']),
        byStatus: _map(j['byStatus']).map((k, v) => MapEntry(k, _int(v))),
      );
}

class LiveCampaign {
  final String id, name, mode, route, vertical, status, callHours;
  final double dialRatio, maxRatio, maxAbandonPct;
  final int maxLines, maxAttempts, retryMinutes;
  final String? consentSource, consentDate, consentAttestedBy;
  final String smsNoAnswer, smsAfterCall;
  final CampaignStats stats;

  const LiveCampaign({
    required this.id,
    required this.name,
    this.mode = 'predictive',
    this.route = 'agents',
    this.vertical = 'general',
    this.status = 'draft',
    this.callHours = '8-21',
    this.dialRatio = 2,
    this.maxRatio = 4,
    this.maxAbandonPct = 3,
    this.maxLines = 10,
    this.maxAttempts = 3,
    this.retryMinutes = 120,
    this.consentSource,
    this.consentDate,
    this.consentAttestedBy,
    this.smsNoAnswer = '',
    this.smsAfterCall = '',
    this.stats = const CampaignStats(),
  });

  factory LiveCampaign.fromJson(Map<String, dynamic> j) => LiveCampaign(
        id: '${j['id']}',
        name: '${j['name'] ?? ''}',
        mode: '${j['mode'] ?? 'predictive'}',
        route: '${j['route'] ?? 'agents'}',
        vertical: '${j['vertical'] ?? 'general'}',
        status: '${j['status'] ?? 'draft'}',
        callHours: '${j['callHours'] ?? '8-21'}',
        dialRatio: _num(j['dialRatio']),
        maxRatio: _num(j['maxRatio']),
        maxAbandonPct: _num(j['maxAbandonPct']),
        maxLines: _int(j['maxLines']),
        maxAttempts: _int(j['maxAttempts']),
        retryMinutes: _int(j['retryMinutes']),
        consentSource: j['consentSource'] as String?,
        consentDate: j['consentDate'] as String?,
        consentAttestedBy: j['consentAttestedBy'] as String?,
        smsNoAnswer: '${j['smsNoAnswer'] ?? ''}',
        smsAfterCall: '${j['smsAfterCall'] ?? ''}',
        stats: CampaignStats.fromJson(_map(j['stats'])),
      );

  bool get running => status == 'running';
  bool get usesMay => route == 'may';
}

class LiveSummary {
  final DateTime? asOf;
  final TodayStats today;
  final List<int> hourly;
  final List<LiveCall> live;
  final List<AgentLive> agents;
  final List<LiveCampaign> campaigns;
  const LiveSummary({
    this.asOf,
    this.today = const TodayStats(),
    this.hourly = const [],
    this.live = const [],
    this.agents = const [],
    this.campaigns = const [],
  });
  factory LiveSummary.fromJson(Map<String, dynamic> j) => LiveSummary(
        asOf: _date(j['asOf']),
        today: TodayStats.fromJson(_map(j['today'])),
        hourly: (j['hourly'] is List)
            ? (j['hourly'] as List).map(_int).toList()
            : const [],
        live: _list(j['live']).map(LiveCall.fromJson).toList(),
        agents: _list(j['agents']).map(AgentLive.fromJson).toList(),
        campaigns: _list(j['campaigns']).map(LiveCampaign.fromJson).toList(),
      );
}

class FeedEvent {
  final int id;
  final DateTime at;
  final String kind;
  final String text;
  final String? phone;
  final String? campaignId;
  const FeedEvent(
    this.id,
    this.at,
    this.kind,
    this.text,
    this.phone,
    this.campaignId,
  );
  factory FeedEvent.fromJson(Map<String, dynamic> j) => FeedEvent(
        _int(j['id']),
        _date(j['at']) ?? DateTime.now(),
        '${j['kind']}',
        '${j['text'] ?? ''}',
        j['phone'] as String?,
        j['campaign_id'] as String?,
      );
}

class SmsMessage {
  final String sid;
  final bool inbound;
  final String remote;
  final String body;
  final String status;
  final String? error;
  final DateTime at;
  const SmsMessage({
    required this.sid,
    required this.inbound,
    required this.remote,
    required this.body,
    required this.status,
    this.error,
    required this.at,
  });
  factory SmsMessage.fromJson(Map<String, dynamic> j) => SmsMessage(
        sid: '${j['sid']}',
        inbound: j['direction'] == 'inbound',
        remote: '${j['remote'] ?? ''}',
        body: '${j['body'] ?? ''}',
        status: '${j['status'] ?? ''}',
        error: j['error'] as String?,
        at: _date(j['at']) ?? DateTime.now(),
      );
  bool get failed => status == 'failed' || status == 'undelivered';
}

class LiveVoicemail {
  final String sid;
  final String? from;
  final int duration;
  final DateTime at;
  final String? transcript;
  final String audioUrl;
  const LiveVoicemail({
    required this.sid,
    this.from,
    this.duration = 0,
    required this.at,
    this.transcript,
    required this.audioUrl,
  });
  factory LiveVoicemail.fromJson(Map<String, dynamic> j) => LiveVoicemail(
        sid: '${j['sid']}',
        from: j['from'] as String?,
        duration: _int(j['duration']),
        at: _date(j['at']) ?? DateTime.now(),
        transcript: j['transcript'] as String?,
        audioUrl: '${j['audioUrl'] ?? ''}',
      );
}

class AgentSeatState {
  final String status; // offline | ready | on_call | wrap | paused
  final String? campaignId;
  final bool seated;
  final Map<String, dynamic>? call;
  const AgentSeatState({
    this.status = 'offline',
    this.campaignId,
    this.seated = false,
    this.call,
  });
  factory AgentSeatState.fromJson(Map<String, dynamic> j) {
    final a = _map(j['agent']);
    return AgentSeatState(
      status: '${a['status'] ?? 'offline'}',
      campaignId: a['campaignId'] as String?,
      seated: a['seated'] == true,
      call: j['call'] is Map ? _map(j['call']) : null,
    );
  }
  Map<String, dynamic>? get lead => call == null ? null : _map(call!['lead']);
  String? get callSid => call?['sid'] as String?;
}

String formatDuration(int seconds) {
  if (seconds < 60) return '${seconds}s';
  final m = seconds ~/ 60;
  if (m < 60) return '${m}m ${seconds % 60}s';
  return '${m ~/ 60}h ${m % 60}m';
}
