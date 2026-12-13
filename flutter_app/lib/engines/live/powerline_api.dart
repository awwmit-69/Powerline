import 'powerline_api_contract.dart';
import 'powerline_api_stub.dart' if (dart.library.html) 'powerline_api_web.dart'
    as implementation;

export 'powerline_api_contract.dart';

PowerlineApiTransport createPowerlineApiTransport() =>
    implementation.createPowerlineApiTransport();
