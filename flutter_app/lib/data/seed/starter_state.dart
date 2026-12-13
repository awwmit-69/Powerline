/// What a fresh install starts with: the real business line and the routing
/// the Twilio Functions actually use. No sample contacts, calls or campaigns.
library;

import '../../domain/models/enums.dart';
import '../../domain/models/models.dart';
import '../../domain/models/models2.dart';
import '../../engines/routing/routing.dart';
import '../repositories/app_repository.dart';

const _callerId = String.fromEnvironment(
  'POWERLINE_CALLER_ID',
  defaultValue: '+16073337825',
);

AppState buildStarterState({DateTime? now}) {
  final at = now ?? DateTime.now();
  return AppState(
    numbers: const [
      PowerlineNumber(
        id: 'pn_twilio_live',
        e164: _callerId,
        label: 'AZD Global main line',
        provider: 'twilio',
        status: 'active',
        isDemo: false,
        a2pStatus: 'unknown',
      ),
    ],
    devices: [
      DeviceRecord(
        id: 'dv_this',
        name: 'This browser',
        type: DeviceType.webSession,
        lastActive: at,
        isThisDevice: true,
      ),
    ],
    routingRules: const [
      RoutingRule(
        id: 'rr_hours',
        name: 'Ring signed-in browsers, then May, then voicemail',
        strategy: RoutingStrategy.ringAll,
        priority: 0,
      ),
    ],
    businessHours: const BusinessHours(),
    settings: const {
      'companyName': 'AZD Global',
      'defaultCountry': 'US',
      'defaultTimeZone': 'America/New_York',
      'defaultCallerId': 'pn_twilio_live',
      'theme': 'dark',
    },
    activityLog: ['${at.toIso8601String()} workspace created'],
  );
}

/// Older builds seeded sample data. Keep only what the user added themselves.
AppState stripSampleData(AppState s) {
  bool real(String id) => !id.contains('_seed') && !id.contains('_demo');
  final starter = buildStarterState();
  return starter.copyWith(
    contacts: s.contacts.where((c) => real(c.id)).toList(),
    companies: s.companies.where((c) => real(c.id)).toList(),
    dnc: s.dnc.where((d) => real(d.id)).toList(),
  );
}
