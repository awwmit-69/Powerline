/// Transport for the PowerLine API (Cloudflare Worker). The web build talks to it
/// through web/powerline_voice.js so the agent session never leaves that file.
library;

class ApiResult {
  final int status;
  final Object? body;
  const ApiResult(this.status, this.body);

  bool get ok => status >= 200 && status < 300;
  Map<String, dynamic> get map =>
      body is Map ? Map<String, dynamic>.from(body as Map) : const {};
  String? get error => map['message'] as String? ?? map['error'] as String?;
}

abstract class PowerlineApiTransport {
  bool get available;
  void init(String baseUrl);
  Future<ApiResult> send(
    String method,
    String path, {
    String? jsonBody,
    bool interactive = false,
  });
  Future<bool> signIn(String tokenUrl);
  Future<String> joinSeat(String campaignId);
  void leaveSeat();
}
