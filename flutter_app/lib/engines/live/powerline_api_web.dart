// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use

import 'dart:async';
import 'dart:convert';
import 'dart:js' as js;

import 'powerline_api_contract.dart';

PowerlineApiTransport createPowerlineApiTransport() => _WebTransport();

class _WebTransport implements PowerlineApiTransport {
  Future<Object?> _promise(String function, List<Object?> args) {
    final completer = Completer<Object?>();
    final promise = js.context.callMethod(function, args) as js.JsObject;
    promise.callMethod('then', [
      js.JsFunction.withThis((Object? _, Object? value) {
        if (!completer.isCompleted) completer.complete(value);
      }),
    ]);
    promise.callMethod('catch', [
      js.JsFunction.withThis((Object? _, Object? error) {
        if (!completer.isCompleted) {
          final msg = error is js.JsObject ? error['message'] : error;
          completer.completeError(msg?.toString() ?? 'Request failed');
        }
      }),
    ]);
    return completer.future;
  }

  @override
  bool get available => js.context.hasProperty('powerlineApi');

  @override
  void init(String baseUrl) {
    if (available) js.context.callMethod('powerlineApiInit', [baseUrl]);
  }

  @override
  Future<ApiResult> send(
    String method,
    String path, {
    String? jsonBody,
    bool interactive = false,
  }) async {
    try {
      final raw = await _promise('powerlineApi', [
        method,
        path,
        jsonBody,
        interactive,
      ]);
      final decoded = jsonDecode(raw.toString()) as Map<String, dynamic>;
      return ApiResult(decoded['status'] as int, decoded['body']);
    } catch (e) {
      return ApiResult(0, {'error': e.toString()});
    }
  }

  @override
  Future<bool> signIn(String tokenUrl) async =>
      (await _promise('powerlineApiSignIn', [tokenUrl])) == true;

  @override
  Future<String> joinSeat(String campaignId) async =>
      (await _promise('powerlineJoinSeat', [campaignId])).toString();

  @override
  void leaveSeat() => js.context.callMethod('powerlineTwilioHangup');
}
