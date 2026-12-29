import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:image/image.dart' as img;

import 'ffi_bindings.dart';
import 'native_engine_v2_bindings.dart';
import 'sd_image.dart';

/// Runs upscaling outside the UI isolate.
///
/// Experimental builds can route through Native Engine V2 CPU/Vulkan. Legacy
/// backends retain the original CPU implementation.
class UpscalerProcessor {
  final String modelPath;
  final int nThreads;
  final SDType wtype;
  final bool useNativeEngineV2;
  final String nativeEngineV2Backend;
  final String nativeEngineV2Library;
  final int androidApiLevel;
  final int tileSize;

  Isolate? _isolate;
  SendPort? _sendPort;
  bool _disposed = false;
  final ReceivePort _receivePort = ReceivePort();
  final Completer<void> _ready = Completer<void>();
  final StreamController<Uint8List> _imageController =
      StreamController<Uint8List>.broadcast();

  int? _scale;
  String? _activeBackend;

  Stream<Uint8List> get imageStream => _imageController.stream;
  Future<void> get ready => _ready.future;
  int? get scale => _scale;
  String get backendLabel => _activeBackend ?? 'Not initialized';

  UpscalerProcessor({
    required this.modelPath,
    required this.nThreads,
    required this.wtype,
    this.useNativeEngineV2 = false,
    this.nativeEngineV2Backend = 'vulkan',
    this.nativeEngineV2Library = 'libpixel-stable-diffusion-v2-vulkan.so',
    this.androidApiLevel = 0,
    this.tileSize = 128,
  }) {
    _receivePort.listen(_handleMessage);
    _initializeIsolate();
  }

  void _handleMessage(dynamic message) {
    if (_disposed || message is! Map) {
      if (message is SendPort && !_disposed) _sendPort = message;
      return;
    }
    if (message['type'] == 'sendPort') {
      final port = message['port'];
      if (port is SendPort) _sendPort = port;
      return;
    }

    switch (message['type']) {
      case 'ready':
        final scaleValue = message['scale'];
        if (scaleValue is num && scaleValue.toInt() > 0) {
          _scale = scaleValue.toInt();
        }
        _activeBackend = message['backend']?.toString() ??
            (useNativeEngineV2 ? 'Native V2' : 'Legacy CPU');
        if (!_ready.isCompleted) _ready.complete();
        break;
      case 'upscaled':
        final scaleValue = message['scale'];
        if (scaleValue is num && scaleValue.toInt() > 0) {
          _scale = scaleValue.toInt();
        }
        final data = message['data'];
        if (data is Uint8List && !_imageController.isClosed) {
          _imageController.add(data);
        }
        break;
      case 'error':
        final error = Exception(
          message['message']?.toString() ?? 'Upscaler error',
        );
        if (!_ready.isCompleted) {
          _ready.completeError(error);
        } else if (!_imageController.isClosed) {
          _imageController.addError(error);
        }
        break;
    }
  }

  Future<void> _initializeIsolate() async {
    try {
      _isolate = await Isolate.spawn(
        _isolateEntryPoint,
        {
          'port': _receivePort.sendPort,
          'modelPath': modelPath,
          'nThreads': nThreads,
          'wtype': wtype.index,
          'useNativeEngineV2': useNativeEngineV2,
          'nativeEngineV2Backend': nativeEngineV2Backend,
          'nativeEngineV2Library': nativeEngineV2Library,
          'androidApiLevel': androidApiLevel,
          'tileSize': tileSize,
        },
      );
    } catch (error) {
      final exception =
          Exception('Failed to initialize upscaler isolate: $error');
      if (!_ready.isCompleted) {
        _ready.completeError(exception);
      } else if (!_imageController.isClosed) {
        _imageController.addError(exception);
      }
    }
  }

  static void _isolateEntryPoint(Map<String, dynamic> args) {
    final SendPort mainSendPort = args['port'] as SendPort;
    final String modelPath = args['modelPath'] as String;
    final int nThreads = args['nThreads'] as int;
    final int wtype = args['wtype'] as int;
    final bool useV2 = args['useNativeEngineV2'] == true;
    final String v2Backend =
        args['nativeEngineV2Backend']?.toString() ?? 'vulkan';
    final String v2Library = args['nativeEngineV2Library']?.toString() ??
        'libpixel-stable-diffusion-v2-vulkan.so';
    final int apiLevel = args['androidApiLevel'] as int? ?? 0;
    final int tileSize = args['tileSize'] as int? ?? 128;

    final ReceivePort isolateReceivePort = ReceivePort();
    NativeEngineV2Upscaler? v2Upscaler;
    Pointer<Void> legacyUpscalerCtx = nullptr;
    var useV2Active = false;
    String? v2FallbackReason;

    void initializeLegacyCpu() {
      FFIBindings.initializeBindings('CPU');
      final modelPathUtf8 = modelPath.toNativeUtf8(allocator: malloc);
      try {
        legacyUpscalerCtx = FFIBindings.newUpscalerCtx(
          modelPathUtf8,
          nThreads,
          wtype,
        );
      } finally {
        malloc.free(modelPathUtf8);
      }
      if (legacyUpscalerCtx.address == 0) {
        throw StateError('Legacy CPU upscaler failed to load the model.');
      }
    }

    try {
      if (!File(modelPath).existsSync()) {
        throw FileSystemException('Upscaler model file not found', modelPath);
      }

      if (useV2) {
        try {
          final engine = NativeEngineV2.open(
            v2Library,
            androidApiLevel: apiLevel,
          );
          v2Upscaler = engine.loadUpscaler(
            modelPath: modelPath,
            threads: nThreads.clamp(1, 64).toInt(),
            backend: v2Backend,
            tileSize: tileSize,
          );
          useV2Active = true;
        } catch (v2Error) {
          // A failed experimental V2 load must not disable the existing
          // upscaler. Retry through the app's original, known CPU backend.
          v2FallbackReason = v2Error.toString();
          initializeLegacyCpu();
        }
      } else {
        initializeLegacyCpu();
      }

      mainSendPort.send(isolateReceivePort.sendPort);
      mainSendPort.send({
        'type': 'ready',
        'scale': useV2Active ? v2Upscaler!.scale : 0,
        'backend': useV2Active
            ? 'Native V2 ${v2Upscaler!.backend}'
            : v2FallbackReason == null
                ? 'Legacy CPU'
                : 'Legacy CPU fallback (V2 unavailable)',
        'warning': v2FallbackReason,
      });
    } catch (error) {
      final fallbackDetails = v2FallbackReason == null
          ? ''
          : '\nV2 initialization also failed: $v2FallbackReason';
      mainSendPort.send({
        'type': 'error',
        'message':
            'Error initializing ${useV2 ? 'Native V2 / Legacy CPU fallback' : 'Legacy CPU'} upscaler: $error$fallbackDetails',
      });
      isolateReceivePort.close();
      return;
    }

    isolateReceivePort.listen((message) {
      if (message is! Map) return;
      switch (message['command']) {
        case 'upscale':
          try {
            final inputData = message['data'] as Uint8List;
            final width = message['width'] as int;
            final height = message['height'] as int;
            final channels = message['channel'] as int;
            if (width < 1 ||
                height < 1 ||
                channels != 3 ||
                inputData.length != width * height * channels) {
              throw ArgumentError('Upscaler input must be a packed RGB image.');
            }

            late Uint8List pngBytes;
            var outputScale = 0;

            if (useV2Active) {
              final upscaler = v2Upscaler;
              if (upscaler == null || upscaler.isClosed) {
                throw StateError('Native V2 upscaler is not available.');
              }
              final output = upscaler.upscale(
                imageData: inputData,
                width: width,
                height: height,
                channels: channels,
              );
              if (output.length != 1) {
                throw StateError(
                  'Native V2 upscaler returned ${output.length} images.',
                );
              }
              final image = output.single;
              final rgba = image.toRgba8888();
              final pngImage = img.Image.fromBytes(
                width: image.width,
                height: image.height,
                bytes: rgba.buffer,
                numChannels: 4,
              );
              pngBytes = Uint8List.fromList(img.encodePng(pngImage));
              outputScale = upscaler.scale;
            } else {
              final inputDataPtr = malloc<Uint8>(inputData.length);
              final inputImage = malloc<SDImage>();
              Pointer<Uint8> outputDataPtr = nullptr;
              try {
                inputDataPtr.asTypedList(inputData.length).setAll(0, inputData);
                inputImage.ref
                  ..width = width
                  ..height = height
                  ..channel = channels
                  ..data = inputDataPtr;

                final outputImage =
                    FFIBindings.upscale(legacyUpscalerCtx, inputImage.ref, 4);
                final outputWidth = outputImage.width;
                final outputHeight = outputImage.height;
                final outputChannels = outputImage.channel;
                outputDataPtr = outputImage.data;
                if (outputDataPtr.address == 0 ||
                    outputWidth < 1 ||
                    outputHeight < 1 ||
                    (outputChannels != 1 &&
                        outputChannels != 3 &&
                        outputChannels != 4)) {
                  throw StateError(
                    'Legacy CPU upscaler returned an invalid image.',
                  );
                }
                final outputLength = outputWidth * outputHeight * outputChannels;
                final outputBytes = outputDataPtr.asTypedList(outputLength);
                final rgba = Uint8List(outputWidth * outputHeight * 4);
                for (var pixel = 0; pixel < outputWidth * outputHeight; pixel++) {
                  final source = pixel * outputChannels;
                  final target = pixel * 4;
                  if (outputChannels == 1) {
                    final gray = outputBytes[source];
                    rgba[target] = gray;
                    rgba[target + 1] = gray;
                    rgba[target + 2] = gray;
                  } else {
                    rgba[target] = outputBytes[source];
                    rgba[target + 1] = outputBytes[source + 1];
                    rgba[target + 2] = outputBytes[source + 2];
                  }
                  rgba[target + 3] =
                      outputChannels == 4 ? outputBytes[source + 3] : 255;
                }
                final pngImage = img.Image.fromBytes(
                  width: outputWidth,
                  height: outputHeight,
                  bytes: rgba.buffer,
                  numChannels: 4,
                );
                pngBytes = Uint8List.fromList(img.encodePng(pngImage));
                if (outputWidth % width == 0 &&
                    outputHeight % height == 0 &&
                    outputWidth ~/ width == outputHeight ~/ height) {
                  outputScale = outputWidth ~/ width;
                }
              } finally {
                if (outputDataPtr.address != 0) malloc.free(outputDataPtr);
                malloc.free(inputImage);
                malloc.free(inputDataPtr);
              }
            }

            mainSendPort.send({
              'type': 'upscaled',
              'data': pngBytes,
              'scale': outputScale,
            });
          } catch (error) {
            mainSendPort.send({
              'type': 'error',
              'message': 'Error during upscale operation: $error',
            });
          }
          break;
        case 'dispose':
          try {
            v2Upscaler?.close();
            if (legacyUpscalerCtx.address != 0) {
              FFIBindings.freeUpscalerCtx(legacyUpscalerCtx);
              legacyUpscalerCtx = nullptr;
            }
          } catch (_) {
            // The isolate is closing; its native allocations are process-local.
          }
          isolateReceivePort.close();
          break;
      }
    });
  }

  Future<void> upscaleImage({
    required Uint8List inputData,
    required int width,
    required int height,
    required int channel,
    required int upscaleFactor,
  }) async {
    await _ready.future;
    if (_disposed) throw StateError('Upscaler has been disposed.');
    final port = _sendPort;
    if (port == null) throw StateError('Upscaler worker port is not ready.');
    port.send({
      'command': 'upscale',
      'data': inputData,
      'width': width,
      'height': height,
      'channel': channel,
      'upscaleFactor': upscaleFactor,
    });
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _sendPort?.send({'command': 'dispose'});
    _isolate?.kill(priority: Isolate.immediate);
    _receivePort.close();
    _imageController.close();
  }
}
