/// Turns a homeowner list (CSV) into rows for POST /api/campaigns/:id/leads.
library;

import 'package:csv/csv.dart';

class LeadParseResult {
  final List<Map<String, Object?>> leads;
  final int skipped;
  final String? phoneColumn;
  const LeadParseResult(this.leads, this.skipped, this.phoneColumn);
}

String _norm(String h) => h.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

int _find(List<String> headers, List<String> names) {
  for (final n in names) {
    final i = headers.indexOf(n);
    if (i >= 0) return i;
  }
  for (var i = 0; i < headers.length; i++) {
    if (names.any((n) => headers[i].contains(n))) return i;
  }
  return -1;
}

const _zeroZipStates = {
  'CT',
  'MA',
  'ME',
  'NH',
  'NJ',
  'PR',
  'RI',
  'VT',
  'VI',
  'CONNECTICUT',
  'MASSACHUSETTS',
  'MAINE',
  'NEW HAMPSHIRE',
  'NEW JERSEY',
  'PUERTO RICO',
  'RHODE ISLAND',
  'VERMONT',
};

LeadParseResult parseLeadCsv(String text) {
  final rows = const CsvToListConverter(
    shouldParseNumbers: false,
    eol: '\n',
  ).convert(text.replaceAll('\r\n', '\n').replaceAll('\r', '\n'));
  if (rows.isEmpty) return const LeadParseResult([], 0, null);
  final headers = rows.first.map((c) => _norm('$c')).toList();
  final phone = _find(headers, [
    'phone',
    'phonenumber',
    'mobile',
    'cell',
    'cellphone',
    'mobilephone',
    'homephone',
    'phone1',
    'telephone',
  ]);
  if (phone < 0) return const LeadParseResult([], 0, null);
  final first =
      _find(headers, ['firstname', 'first', 'fname', 'ownerfirstname']);
  final last = _find(headers, ['lastname', 'last', 'lname', 'ownerlastname']);
  final full = _find(headers, ['name', 'fullname', 'ownername', 'owner']);
  final address =
      _find(headers, ['address', 'propertyaddress', 'street', 'address1']);
  final city = _find(headers, ['city', 'propertycity']);
  final state = _find(headers, ['state', 'st', 'propertystate']);
  final zip = _find(headers, ['zip', 'zipcode', 'postalcode', 'propertyzip']);
  final known = {phone, first, last, full, address, city, state, zip}
    ..remove(-1);

  String? cell(List<dynamic> r, int i) {
    if (i < 0 || i >= r.length) return null;
    final v = '${r[i]}'.trim();
    return v.isEmpty ? null : v;
  }

  final leads = <Map<String, Object?>>[];
  var skipped = 0;
  for (final r in rows.skip(1)) {
    if (r.every((c) => '$c'.trim().isEmpty)) continue;
    final p = cell(r, phone);
    if (p == null) {
      skipped++;
      continue;
    }
    var fn = cell(r, first);
    var ln = cell(r, last);
    if (fn == null && full >= 0) {
      final parts = (cell(r, full) ?? '').split(RegExp(r'\s+'));
      if (parts.isNotEmpty && parts.first.isNotEmpty) {
        fn = parts.first;
        ln ??= parts.length > 1 ? parts.sublist(1).join(' ') : null;
      }
    }
    // ZIP codes stay strings: keep leading zeros, cut ZIP+4 to 5 digits.
    var z = cell(r, zip)?.replaceAll(RegExp(r'[^0-9]'), '');
    if (z != null && z.length > 5) z = z.substring(0, 5);
    // A 4-digit ZIP lost its leading zero in a spreadsheet. Only put it back
    // when the state is one whose ZIP codes start with 0.
    final st = cell(r, state)?.toUpperCase();
    if (z != null && z.length == 4 && _zeroZipStates.contains(st)) z = '0$z';
    final extra = <String, String>{};
    for (var i = 0; i < r.length && i < headers.length; i++) {
      if (known.contains(i)) continue;
      final v = '${r[i]}'.trim();
      if (v.isNotEmpty) extra['${rows.first[i]}'] = v;
    }
    leads.add({
      'phone': p,
      'first_name': fn,
      'last_name': ln,
      'address': cell(r, address),
      'city': cell(r, city),
      'state': cell(r, state),
      'zip': z,
      if (extra.isNotEmpty) 'extra': extra,
    });
  }
  return LeadParseResult(leads, skipped, '${rows.first[phone]}');
}
