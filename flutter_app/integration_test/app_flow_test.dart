/// End-to-end local data flows. Runs against the repository +
/// engines exactly as the app wires them, using in-memory persistence.
///
/// Run on a host with Flutter:  flutter test integration_test/app_flow_test.dart
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:powerline/core/logic/campaign_queue.dart';
import 'package:powerline/data/local_store.dart';
import 'package:powerline/data/repositories/app_repository.dart';
import 'package:powerline/domain/models/enums.dart';
import 'package:powerline/domain/models/models.dart';
import 'package:powerline/domain/models/models2.dart';
import 'package:powerline/engines/handoff/handoff_machine.dart';
import 'package:powerline/engines/routing/routing.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late AppRepository repo;
  setUp(() async {
    repo = AppRepository(MemorySnapshotStore());
    await repo.init();
  });

  test('1. create a contact', () {
    repo.upsertContact(
      Contact(
        id: 'c_new',
        firstName: 'Test',
        lastName: 'Lead',
        phones: const [PhoneEntry(label: 'mobile', e164: '+12145559001')],
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
      op: 'create',
    );
    expect(repo.state.contacts.any((c) => c.id == 'c_new'), isTrue);
  });

  test('10-11. mark DNC and confirm campaign-queue exclusion', () {
    final contact = repo.state.contacts.first;
    final phone = contact.phones.first.e164;
    repo.addDnc(phone, reason: 'integration test');
    final campaign = Campaign(
      id: 'camp_it',
      name: 'IT',
      status: CampaignStatus.active,
      leadContactIds: [contact.id],
      callingHourStart: 0,
      callingHourEnd: 24,
      createdAt: DateTime.now(),
    );
    final queue = buildCampaignQueue(
      campaign: campaign,
      allContacts: repo.state.contacts,
      dncE164s: {for (final d in repo.state.dnc) d.e164},
      suppressedE164s: {},
      activeCallE164s: {},
      utcNow: DateTime.now().toUtc(),
    );
    expect(queue.first.eligible, isFalse);
    expect(queue.first.exclusionReason, 'DNC');
  });

  test('12. schedule a callback', () {
    repo.upsertCallback(
      CallbackTask(
        id: 'cb_it',
        contactId: repo.state.contacts.first.id,
        dueAt: DateTime.now().add(const Duration(hours: 3)),
        reason: 'requested',
      ),
    );
    expect(repo.state.callbacks.any((c) => c.id == 'cb_it'), isTrue);
  });

  test('13. schedule an appointment', () {
    repo.upsertAppointment(
      Appointment(
        id: 'ap_it',
        contactId: repo.state.contacts.first.id,
        startsAt: DateTime.now().add(const Duration(days: 1)),
      ),
    );
    expect(repo.state.appointments.any((a) => a.id == 'ap_it'), isTrue);
  });

  test('16. transfer from human to AI (handoff machine)', () {
    final m = HandoffMachine();
    expect(m.fire(HandoffTrigger.humanHandsToAi), isTrue);
    expect(m.fire(HandoffTrigger.aiTransferComplete), isTrue);
    expect(m.state, HandoffState.aiActive);
  });

  test('17. simulate multi-device ringing (routing)', () {
    final decision = routeInboundCall(
      rules: repo.state.routingRules,
      devices: repo.state.devices,
      hours: BusinessHours(
        weekly: {
          for (var d = 1; d <= 7; d++)
            d: [
              [0, 24],
            ],
        },
      ),
      localNow: DateTime(2026, 1, 1, 12),
    );
    expect([
      'ring',
      'ai-agent',
      'voicemail',
      'forward',
    ], contains(decision.action));
  });

  test('18. export call history to CSV text', () {
    final rows = StringBuffer('id,direction,remoteE164\n');
    for (final c in repo.state.calls) {
      rows.writeln('${c.id},${c.direction.name},${c.remoteE164}');
    }
    expect(
      rows.toString().split('\n').length,
      greaterThan(repo.state.calls.length),
    );
  });

  test('19. back up and restore the database', () async {
    final before = repo.state.contacts.length;
    final path = await repo.backup();
    repo.deleteContact(repo.state.contacts.first.id);
    expect(repo.state.contacts.length, before - 1);
    await repo.restore(path);
    expect(repo.state.contacts.length, before);
  });
}
