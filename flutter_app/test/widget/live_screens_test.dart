import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:powerline/core/theme/theme.dart';
import 'package:powerline/data/local_store.dart';
import 'package:powerline/data/repositories/app_repository.dart';
import 'package:powerline/engines/live/live_providers.dart';
import 'package:powerline/engines/live/powerline_api.dart';
import 'package:powerline/features/analytics/analytics_screen.dart';
import 'package:powerline/features/calls/calls_screen.dart';
import 'package:powerline/features/campaigns/campaigns_screen.dart';
import 'package:powerline/features/dialpad/dialpad_screen.dart';
import 'package:powerline/features/home/home_screen.dart';
import 'package:powerline/features/messages/messages_screen.dart';
import 'package:powerline/features/settings/live_server_panel.dart';
import 'package:powerline/features/voicemail/voicemail_screen.dart';
import 'package:powerline/providers.dart';

/// Answers API calls from a fixed table, like the PowerLine server would.
class FakeTransport implements PowerlineApiTransport {
  final Map<String, Object> routes;
  final List<String> calls = [];
  FakeTransport(this.routes);

  @override
  bool get available => true;
  @override
  void init(String baseUrl) {}
  @override
  Future<ApiResult> send(
    String method,
    String path, {
    String? jsonBody,
    bool interactive = false,
  }) async {
    calls.add('$method $path');
    final body = routes['$method ${path.split('?').first}'];
    if (body == null) return const ApiResult(404, {'error': 'not_found'});
    return ApiResult(200, jsonDecode(jsonEncode(body)));
  }

  @override
  Future<bool> signIn(String tokenUrl) async => true;
  @override
  Future<String> joinSeat(String campaignId) async => 'ok';
  @override
  void leaveSeat() {}
}

final _now = DateTime.now().toUtc().toIso8601String();

final _call = {
  'sid': 'CA1',
  'direction': 'outbound',
  'remote': '+16025550123',
  'status': 'completed',
  'answeredBy': 'human',
  'startedAt': _now,
  'duration': 95,
  'campaignId': 'c1',
  'route': 'agents',
  'name': 'Dana Rivers',
};

final _campaign = {
  'id': 'c1',
  'name': 'Phoenix roofing list',
  'mode': 'predictive',
  'route': 'agents',
  'vertical': 'roofing',
  'status': 'running',
  'callHours': '8-21',
  'dialRatio': 2.0,
  'maxRatio': 3.0,
  'maxAbandonPct': 3,
  'maxLines': 10,
  'maxAttempts': 3,
  'retryMinutes': 120,
  'consentSource': 'Web form',
  'consentDate': '2026-12-01',
  'stats': {'leads': 250, 'remaining': 180, 'dialed': 70},
};

final _routes = <String, Object>{
  'GET /api/summary': {
    'asOf': _now,
    'today': {
      'total': 42,
      'inbound': 5,
      'outbound': 37,
      'connected': 18,
      'missed': 2,
      'talkSeconds': 3600,
      'smsOut': 9,
      'smsIn': 3,
    },
    'hourly': List.filled(24, 1),
    'live': [],
    'agents': [
      {'id': 'agent1', 'status': 'ready'},
    ],
    'campaigns': [_campaign],
  },
  'GET /api/feed': {
    'events': [
      {'id': 1, 'at': _now, 'kind': 'answered', 'text': 'Dana Rivers answered'},
    ],
  },
  'GET /api/calls': {
    'calls': [_call],
  },
  'GET /api/campaigns': {
    'campaigns': [_campaign],
  },
  'GET /api/messages': {
    'messages': [
      {
        'sid': 'SM1',
        'direction': 'inbound',
        'remote': '+16025550123',
        'body': 'Thursday at 3 works',
        'status': 'received',
        'at': _now,
      },
    ],
  },
  'GET /api/voicemails': {
    'voicemails': [
      {
        'sid': 'RE1',
        'from': '+16025550123',
        'duration': 22,
        'at': _now,
        'transcript': 'Call me back about the roof',
        'audioUrl': 'https://api.test/media/recording/RE1',
      },
    ],
  },
  'GET /api/settings': {
    'missed_call_sms': 'Sorry we missed you. {company}',
    'callerId': '+16052058454',
    'a2pMessagingService': false,
  },
  'GET /api/suppression': {
    'items': [
      {
        'phone': '+16025550199',
        'channel': 'all',
        'reason': 'replied STOP',
        'at': _now,
      },
    ],
  },
};

Future<ProviderContainer> _container({bool live = true}) async {
  final repo = AppRepository(MemorySnapshotStore());
  await repo.init();
  return ProviderContainer(
    overrides: [
      appRepositoryProvider.overrideWithValue(repo),
      snapshotStoreProvider.overrideWithValue(MemorySnapshotStore()),
      powerlineApiProvider.overrideWithValue(
        PowerlineApi(FakeTransport(_routes), live ? 'https://api.test' : ''),
      ),
    ],
  );
}

Future<void> _show(
  WidgetTester tester,
  ProviderContainer c,
  Widget child, {
  Size size = const Size(1400, 1400),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        theme: powerlineTheme(),
        home: Scaffold(body: child),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

/// Unmounts the screen and stops the polling timers.
Future<void> _done(WidgetTester tester, ProviderContainer c) async {
  await tester.pumpWidget(const SizedBox());
  c.dispose();
  await tester.pump();
}

void main() {
  testWidgets('Home shows live numbers from the server', (tester) async {
    final c = await _container();
    await _show(tester, c, const HomeScreen());
    expect(find.text('Calls today'), findsOneWidget);
    expect(find.text('42'), findsOneWidget);
    expect(find.text('Phoenix roofing list'), findsWidgets);
    expect(find.textContaining('Dana Rivers answered'), findsOneWidget);
    await _done(tester, c);
  });

  testWidgets('Screens say plainly when no server is configured', (
    tester,
  ) async {
    final c = await _container(live: false);
    await _show(tester, c, const HomeScreen());
    expect(find.textContaining('Live data is not connected'), findsWidgets);
    expect(find.text('42'), findsNothing);
    await _done(tester, c);
  });

  testWidgets('Calls shows real call log rows', (tester) async {
    final c = await _container();
    await _show(tester, c, const CallsScreen());
    expect(find.textContaining('Dana Rivers'), findsWidgets);
    await _done(tester, c);
  });

  testWidgets('Messages groups texts into threads', (tester) async {
    final c = await _container();
    await _show(tester, c, const MessagesScreen());
    expect(find.textContaining('Thursday at 3 works'), findsWidgets);
    await _done(tester, c);
  });

  testWidgets('Voicemail shows the transcript', (tester) async {
    final c = await _container();
    await _show(tester, c, const VoicemailScreen());
    expect(find.textContaining('Call me back about the roof'), findsWidgets);
    await _done(tester, c);
  });

  testWidgets('Campaigns lists server campaigns', (tester) async {
    final c = await _container();
    await _show(tester, c, const CampaignsScreen());
    expect(find.text('Phoenix roofing list'), findsWidgets);
    expect(find.text('New campaign'), findsOneWidget);
    await _done(tester, c);
  });

  testWidgets('Analytics has no simulated-data badge', (tester) async {
    final c = await _container();
    await _show(tester, c, const AnalyticsScreen());
    expect(find.textContaining('SIMULATED'), findsNothing);
    expect(find.textContaining('DEMO'), findsNothing);
    await _done(tester, c);
  });

  testWidgets('Server panel shows caller ID and Do-Not-Contact list', (
    tester,
  ) async {
    final c = await _container();
    await _show(tester, c, const LiveServerPanel());
    expect(find.textContaining('605'), findsWidgets);
    expect(find.textContaining('602'), findsWidgets);
    expect(find.textContaining('30034'), findsOneWidget);
    await _done(tester, c);
  });

  testWidgets('Dialpad formats input and has no demo controls', (
    tester,
  ) async {
    final c = await _container();
    await _show(tester, c, const DialpadScreen());
    expect(find.text('Dialpad'), findsOneWidget);
    expect(find.textContaining('DEMO'), findsNothing);
    await tester.tap(find.widgetWithText(OutlinedButton, '2'));
    await tester.tap(find.widgetWithText(OutlinedButton, '1'));
    await tester.tap(find.widgetWithText(OutlinedButton, '4'));
    await tester.pump();
    expect(find.textContaining('214'), findsWidgets);
    await _done(tester, c);
  });
}
