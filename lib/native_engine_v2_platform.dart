import 'package:flutter/services.dart';

/// Android API-level query used by the experimental native engine guard.
class NativeEngineV2Platform {
  static const MethodChannel _channel =
      MethodChannel('local_diffusion/platform_info');

  static Future<int> androidApiLevel() async {
    try {
      return await _channel.invokeMethod<int>('androidApiLevel') ?? 0;
    } on MissingPluginException {
      return 0;
    } on PlatformException {
      return 0;
    }
  }
}
