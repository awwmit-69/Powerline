import 'package:flutter_test/flutter_test.dart';
import 'package:powerline/data/local_store.dart';
import 'package:powerline/data/repositories/app_repository.dart';
import 'package:powerline/domain/models/enums.dart';
import 'package:powerline/domain/models/models.dart';

void main() {
  test('backup and restore round-trip via memory store', () async {
    final store = MemorySnapshotStore();
    final repo = AppRepository(store);
    await repo.init();
    final origContacts = repo.state.contacts.length;
    final backupPath = await repo.backup();
    // mutate
    repo.upsertContact(
      Contact(
        id: 'newc',
        firstName: 'Temp',
        lastName: 'Rary',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
      op: 'create',
    );
    expect(repo.state.contacts.length, origContacts + 1);
    await repo.restore(backupPath);
    expect(repo.state.contacts.length, origContacts);
  });

  test('DNC enforcement via repository', () async {
    final repo = AppRepository(MemorySnapshotStore());
    await repo.init();
    expect(repo.isDnc('+19995550000'), isFalse);
    repo.addDnc('+19995550000', reason: 'test');
    expect(repo.isDnc('+19995550000'), isTrue);
  });

  test('message state transition guard in repo', () async {
    final repo = AppRepository(MemorySnapshotStore());
    await repo.init();
    final conv = repo.ensureConversation('+12145550777');
    final msg = Message(
      id: 'm1',
      conversationId: conv.id,
      direction: CallDirection.outbound,
      body: 'hi',
      state: MessageState.sending,
      createdAt: DateTime.now(),
    );
    repo.addMessage(msg);
    repo.updateMessageState('m1', MessageState.sent);
    expect(
      repo.state.messages.firstWhere((m) => m.id == 'm1').state,
      MessageState.sent,
    );
    // illegal jump ignored
    repo.updateMessageState('m1', MessageState.draft);
    expect(
      repo.state.messages.firstWhere((m) => m.id == 'm1').state,
      MessageState.sent,
    );
  });
}
