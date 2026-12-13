import 'package:flutter_test/flutter_test.dart';
import 'package:powerline/data/seed/starter_state.dart';
import 'package:powerline/domain/models/models.dart';
import 'package:powerline/engines/live/live_models.dart';
import 'package:powerline/features/analytics/live_analytics.dart';
import 'package:powerline/features/campaigns/lead_csv.dart';

LiveCall _call(
  String status, {
  String direction = 'outbound',
  String? answeredBy,
  int duration = 0,
  bool abandoned = false,
  String? route,
  String? disposition,
  String remote = '+16025550100',
}) =>
    LiveCall.fromJson({
      'sid': 'CA$status$duration',
      'direction': direction,
      'remote': remote,
      'status': status,
      'answeredBy': answeredBy,
      'startedAt': DateTime(2026, 12, 10, 14).toUtc().toIso8601String(),
      'duration': duration,
      'abandoned': abandoned,
      'route': route,
      'disposition': disposition,
    });

void main() {
  group('lead CSV', () {
    test('finds columns by common header names and keeps ZIPs as text', () {
      final r = parseLeadCsv(
        'Owner Name,Phone Number,Property Address,City,State,Zip,Roof Age\n'
        'Dana Rivers,(602) 555-0123,12 Elm St,Phoenix,AZ,85004-1234,18\n'
        'Sam Lee,,9 Oak Ave,Newark,NJ,7102,4\n'
        'Ann Cho,201-555-0100,1 Main St,Hoboken,NJ,7030,9\n'
        'Bo Park,480-555-0111,5 Pine,Tempe,AZ,8528,12\n',
      );
      expect(r.phoneColumn, 'Phone Number');
      expect(r.leads.length, 3);
      expect(r.skipped, 1); // Sam Lee has no phone
      final dana = r.leads[0];
      expect(dana['first_name'], 'Dana');
      expect(dana['last_name'], 'Rivers');
      expect(dana['zip'], '85004'); // ZIP+4 cut to 5 digits
      expect((dana['extra'] as Map)['Roof Age'], '18');
      expect(r.leads[1]['zip'], '07030'); // NJ lost its leading zero
      expect(r.leads[2]['zip'], '8528'); // AZ: left alone, not guessed
    });

    test('uses first and last name columns when present', () {
      final r =
          parseLeadCsv('first_name,last_name,mobile\nAl,Grant,6025550144\n');
      expect(r.leads.single['first_name'], 'Al');
      expect(r.leads.single['last_name'], 'Grant');
      expect(r.leads.single['phone'], '6025550144');
    });
  });

  group('call analytics', () {
    test('counts outcomes from the real call log', () {
      final a = analyzeCalls([
        _call('completed', answeredBy: 'human', duration: 120),
        _call('completed', answeredBy: 'machine_end_beep', duration: 30),
        _call('no-answer'),
        _call('busy'),
        _call(
          'completed',
          answeredBy: 'human',
          duration: 8,
          abandoned: true,
        ),
        _call('no-answer', direction: 'inbound', remote: '+16025550999'),
        _call(
          'completed',
          answeredBy: 'human',
          duration: 60,
          route: 'may',
          disposition: 'appointment',
        ),
      ]);
      expect(a.total, 7);
      expect(a.outbound, 6);
      expect(a.inbound, 1);
      expect(a.connected, 2);
      expect(a.machine, 1);
      expect(a.noAnswer, 2);
      expect(a.busy, 1);
      expect(a.missed, 1);
      expect(a.abandoned, 1);
      expect(a.mayCalls, 1);
      expect(a.talkSeconds, 180);
      expect(a.dispositions['appointment'], 1);
      expect(a.uniqueNumbers, 2);
      expect(a.abandonRate, closeTo(1 / 3, 0.001));
      expect(a.contactRate, closeTo(2 / 6, 0.001));
    });

    test('text analytics', () {
      SmsMessage m(bool inbound, String status, String remote) =>
          SmsMessage.fromJson({
            'sid': 'SM$remote$status',
            'direction': inbound ? 'inbound' : 'outbound-api',
            'remote': remote,
            'status': status,
            'body': 'x',
            'at': DateTime.now().toUtc().toIso8601String(),
          });
      final s = analyzeSms([
        m(false, 'delivered', '+1602'),
        m(false, 'undelivered', '+1603'),
        m(true, 'received', '+1602'),
      ]);
      expect(s.sent, 2);
      expect(s.received, 1);
      expect(s.failed, 1);
      expect(s.delivered, 1);
      expect(s.conversations, 2);
      expect(s.deliveryRate, 0.5);
    });
  });

  group('starter state', () {
    test('has the real number and no sample contacts or calls', () {
      final s = buildStarterState();
      expect(s.numbers.single.isDemo, isFalse);
      expect(s.numbers.single.provider, 'twilio');
      expect(s.contacts, isEmpty);
      expect(s.calls, isEmpty);
      expect(s.campaigns, isEmpty);
    });

    test('stripping sample data keeps contacts the user added', () {
      final now = DateTime.now();
      final mixed = buildStarterState().copyWith(
        contacts: [
          Contact(
              id: 'ct_seed_1',
              firstName: 'Sample',
              lastName: 'Row',
              createdAt: now,
              updatedAt: now),
          Contact(
              id: 'ct_8f2',
              firstName: 'Real',
              lastName: 'Person',
              createdAt: now,
              updatedAt: now),
        ],
      );
      final s = stripSampleData(mixed);
      expect(s.contacts.map((c) => c.firstName), ['Real']);
    });
  });
}
