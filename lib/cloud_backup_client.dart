import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'dart:math';

import 'package:flutter/services.dart';

/// Small Flutter bridge for the optional native MEGA backup integration.
///
/// The native SDK performs account encryption and uploads. This class never
/// receives or stores account passwords or session tokens.
class CloudBackupClient {
  CloudBackupClient._();

  static const MethodChannel _channel =
      MethodChannel('local_diffusion/mega_backup');

  static Future<Map<String, dynamic>> getState() async {
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>('getState');
      return result ?? <String, dynamic>{'configured': false};
    } on PlatformException catch (error) {
      return <String, dynamic>{
        'configured': false,
        'status': error.message ?? 'Cloud backup is unavailable.',
      };
    } on MissingPluginException {
      return <String, dynamic>{
        'configured': false,
        'status': 'The native MEGA SDK is not included in this build.',
      };
    }
  }

  static Future<Map<String, dynamic>> login({
    required String email,
    required String password,
  }) async {
    try {
      return await _channel.invokeMapMethod<String, dynamic>(
            'login',
            <String, dynamic>{'email': email, 'password': password},
          ) ??
          <String, dynamic>{'success': false, 'message': 'No response from MEGA.'};
    } on PlatformException catch (error) {
      return <String, dynamic>{
        'success': false,
        'message': error.message ?? 'MEGA sign-in failed.',
      };
    } on MissingPluginException {
      return <String, dynamic>{
        'success': false,
        'message': 'The native MEGA SDK is not included in this build.',
      };
    }
  }

  static Future<Map<String, dynamic>> logout() async {
    try {
      return await _channel.invokeMapMethod<String, dynamic>('logout') ??
          <String, dynamic>{'success': false, 'message': 'No response from MEGA.'};
    } on PlatformException catch (error) {
      return <String, dynamic>{
        'success': false,
        'message': error.message ?? 'MEGA sign-out failed.',
      };
    }
  }

  static Future<bool> setBackupEnabled(bool enabled) async {
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'setBackupEnabled',
        <String, dynamic>{'enabled': enabled},
      );
      return result?['success'] == true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> setWifiOnly(bool enabled) async {
    try {
      await _channel.invokeMethod<void>(
        'setWifiOnly',
        <String, dynamic>{'enabled': enabled},
      );
    } catch (_) {
      // Settings are optional and must never interrupt generation.
    }
  }

  static Future<void> setAllowMobileData(bool enabled) async {
    try {
      await _channel.invokeMethod<void>(
        'setAllowMobileData',
        <String, dynamic>{'enabled': enabled},
      );
    } catch (_) {
      // Settings are optional and must never interrupt generation.
    }
  }

  /// Submit generated PNG bytes for upload. The native side checks the
  /// cloud-backup switch and signs-in state before saving a temporary copy.
  /// Prompts and negative prompts are deliberately never sent.
  static Future<void> enqueueGeneratedImage({
    required Uint8List imageBytes,
    required int width,
    required int height,
    required String mode,
  }) async {
    if (imageBytes.isEmpty) return;

    final id =
        '${DateTime.now().microsecondsSinceEpoch}_${Random.secure().nextInt(0x7fffffff).toRadixString(16)}';
    final safeMode = mode
        .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '-')
        .replaceAll(RegExp(r'-+'), '-')
        .replaceAll(RegExp(r'^-|-$'), '');
    final name = 'Local-Diffusion-${safeMode.isEmpty ? "Image" : safeMode}-'
        '${width}x${height}-${DateTime.now().millisecondsSinceEpoch}.png';

    try {
      await _channel.invokeMapMethod<String, dynamic>(
        'enqueueImage',
        <String, dynamic>{
          'bytes': imageBytes,
          'fileName': name,
          'itemId': id,
        },
      );
    } catch (_) {
      // A cloud-backup issue must never block gallery saving or generation.
    }
  }
}
