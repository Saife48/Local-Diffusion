import 'dart:io';

import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

/// Starts a user-visible Android foreground service while the native
/// diffusion isolate is generating. The native service holds a partial
/// wake lock only for the active generation and releases it on completion.
class GenerationKeepAlive {
  GenerationKeepAlive._();

  static const MethodChannel _channel =
      MethodChannel('local_diffusion/generation_service');

  static Future<bool> start() async {
    if (!Platform.isAndroid) return false;

    try {
      // Android 13+ needs this runtime permission for the persistent
      // notification to appear in the notification drawer.
      final notificationStatus = await Permission.notification.status;
      if (notificationStatus.isDenied) {
        await Permission.notification.request();
      }

      return await _channel.invokeMethod<bool>('start') ?? false;
    } on PlatformException catch (error) {
      // Generation can still run in the foreground if service start fails.
      // The UI remains usable; background continuation is not guaranteed.
      // ignore: avoid_print
      print('Could not start generation foreground service: ' + (error.message ?? 'unknown error'));
      return false;
    } catch (error) {
      // ignore: avoid_print
      print('Could not start generation foreground service: ' + error.toString());
      return false;
    }
  }

  static Future<void> stop() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('stop');
    } catch (error) {
      // ignore: avoid_print
      print('Could not stop generation foreground service: ' + error.toString());
    }
  }
}
