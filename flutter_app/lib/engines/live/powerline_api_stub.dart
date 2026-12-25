import 'powerline_api_contract.dart';

PowerlineApiTransport createPowerlineApiTransport() => _Unavailable();

class _Unavailable implements PowerlineApiTransport {
  @override
  bool get available => false;
  @override
  void init(String baseUrl) {}
  @override
  Future<ApiResult> send(
    String method,
    String path, {
    String? jsonBody,
    bool interactive = false,
  }) async =>
      const ApiResult(
          0, {'error': 'PowerLine live data runs on PowerLine Web.'});
  @override
  Future<bool> signIn(String tokenUrl) async => false;
  @override
  Future<String> joinSeat(String campaignId) async =>
      throw UnsupportedError('The dialer seat runs on PowerLine Web.');
  @override
  void leaveSeat() {}
}
