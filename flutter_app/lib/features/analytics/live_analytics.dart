/// Numbers for the Analytics screen, worked out from the real call and text
/// logs. Pure functions so they can be unit tested.
library;

import '../../engines/live/live_models.dart';

class CallAnalytics {
  final int total, outbound, inbound, connected, machine, noAnswer, busy;
  final int failed, missed, abandoned, talkSeconds, mayCalls, uniqueNumbers;
  final int connectedOutbound;
  final Map<DateTime, int> perDay;
  final Map<String, int> dispositions;
  const CallAnalytics({
    required this.total,
    required this.outbound,
    required this.inbound,
    required this.connected,
    required this.machine,
    required this.noAnswer,
    required this.busy,
    required this.failed,
    required this.missed,
    required this.abandoned,
    required this.talkSeconds,
    required this.mayCalls,
    required this.uniqueNumbers,
    required this.connectedOutbound,
    required this.perDay,
    required this.dispositions,
  });

  double get contactRate => outbound == 0 ? 0 : connectedOutbound / outbound;

  double get avgTalk => connected == 0 ? 0 : talkSeconds / connected;
  double get abandonRate {
    final humans = connected + abandoned;
    return humans == 0 ? 0 : abandoned / humans;
  }
}

CallAnalytics analyzeCalls(List<LiveCall> calls) {
  var outbound = 0, inbound = 0, connected = 0, machine = 0, noAnswer = 0;
  var busy = 0, failed = 0, missed = 0, abandoned = 0, talk = 0, may = 0;
  var connectedOut = 0;
  final numbers = <String>{};
  final perDay = <DateTime, int>{};
  final dispositions = <String, int>{};
  for (final c in calls) {
    c.direction == 'inbound' ? inbound++ : outbound++;
    if (c.connected) {
      connected++;
      if (c.direction != 'inbound') connectedOut++;
      talk += c.duration;
    }
    if (c.machine) machine++;
    if (c.status == 'no-answer') noAnswer++;
    if (c.status == 'busy') busy++;
    if (c.status == 'failed') failed++;
    if (c.missed) missed++;
    if (c.abandoned) abandoned++;
    if (c.route == 'may') may++;
    if (c.remote.isNotEmpty) numbers.add(c.remote);
    final d = c.startedAt?.toLocal();
    if (d != null) {
      final day = DateTime(d.year, d.month, d.day);
      perDay[day] = (perDay[day] ?? 0) + 1;
    }
    if (c.disposition != null) {
      dispositions[c.disposition!] = (dispositions[c.disposition!] ?? 0) + 1;
    }
  }
  return CallAnalytics(
    total: calls.length,
    outbound: outbound,
    inbound: inbound,
    connected: connected,
    machine: machine,
    noAnswer: noAnswer,
    busy: busy,
    failed: failed,
    missed: missed,
    abandoned: abandoned,
    talkSeconds: talk,
    mayCalls: may,
    uniqueNumbers: numbers.length,
    connectedOutbound: connectedOut,
    perDay: perDay,
    dispositions: dispositions,
  );
}

class SmsAnalytics {
  final int sent, received, failed, delivered, conversations;
  const SmsAnalytics(this.sent, this.received, this.failed, this.delivered,
      this.conversations);
  double get deliveryRate => sent == 0 ? 0 : delivered / sent;
}

SmsAnalytics analyzeSms(List<SmsMessage> msgs, {DateTime? since}) {
  var sent = 0, received = 0, failed = 0, delivered = 0;
  final threads = <String>{};
  for (final m in msgs) {
    if (since != null && m.at.isBefore(since)) continue;
    threads.add(m.remote);
    if (m.inbound) {
      received++;
    } else {
      sent++;
      if (m.failed) failed++;
      if (m.status == 'delivered') delivered++;
    }
  }
  return SmsAnalytics(sent, received, failed, delivered, threads.length);
}
