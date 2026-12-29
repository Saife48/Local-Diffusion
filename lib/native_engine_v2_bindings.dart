import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'native_engine_v2_memory_profile.dart';

typedef _SdProgressNative = Void Function(
  Pointer<_SdGenerationProgress> event,
  Pointer<Void> userdata,
);

final class _SdGenerationProgress extends Struct {
  external Pointer<Utf8> stage;
  external Pointer<Utf8> detail;
  external Pointer<Utf8> unit;
  @Int64()
  external int completed;
  @Int64()
  external int total;
  external Pointer<Void> stageData;
}

final class _SdProgressFrames extends Struct {
  @Int32()
  external int frameCount;
  external Pointer<Pointer<Void>> frames;
}

final class _SdSamplingProgress extends Struct {
  @Int32()
  external int samplePass;
  @Float()
  external double stepSeconds;
  external _SdProgressFrames denoised;
  external _SdProgressFrames noisy;
}

final class _SdPreviewOptions extends Struct {
  external Pointer<Utf8> mode;
  @Int32()
  external int interval;
  @Bool()
  external bool denoised;
  @Bool()
  external bool noisy;
}

final class _SdProgressOptions extends Struct {
  @Bool()
  external bool consoleProgress;
  external _SdPreviewOptions preview;
}

final class _SdEmbedding extends Struct {
  external Pointer<Utf8> name;
  external Pointer<Utf8> path;
}

final class _SdLora extends Struct {
  @Bool()
  external bool isHighNoise;
  @Float()
  external double multiplier;
  external Pointer<Utf8> path;
}

/// Isolated bindings for the pinned opaque-options stable-diffusion.cpp API.
/// The experimental V2 native library requires Android API 29 or newer because the Tensor G2 NNAPI extension uses explicit-device APIs introduced in API 29.
/// Never pass this library to the legacy FFIBindings class.
class NativeEngineV2 {
  static SendPort? _progressPort;
  static NativeEngineV2? _progressEngine;

  @pragma('vm:entry-point')
  static void _dispatchProgress(
    Pointer<_SdGenerationProgress> event,
    Pointer<Void> userdata,
  ) {
    final port = _progressPort;
    if (port == null || event.address == 0) return;

    var step = 0;
    var steps = 0;
    var stepSeconds = 0.0;
    try {
      final value = event.ref;
      step = value.completed;
      steps = value.total;
      String readText(Pointer<Utf8> pointer) =>
          pointer.address == 0 ? '' : pointer.toDartString();
      final stage = readText(value.stage);
      final detail = readText(value.detail);
      final unit = readText(value.unit);
      if (stage == 'sampling' && steps > 0) {
        var samplePass = 1;
        Uint8List? previewRgba;
        int? previewWidth;
        int? previewHeight;
        var previewStatus = 'waiting';

        if (value.stageData.address != 0) {
          final sample = value.stageData.cast<_SdSamplingProgress>().ref;
          stepSeconds = sample.stepSeconds;
          samplePass = sample.samplePass;

          // The pinned C API lends preview tensors only until this callback
          // returns. Copy the first denoised frame before crossing isolates.
          final frames = sample.denoised;
          final engine = _progressEngine;
          if (engine != null &&
              frames.frameCount > 0 &&
              frames.frames.address != 0) {
            final tensor = frames.frames.value;
            if (tensor.address != 0) {
              final preview = engine._copyImageTensor(tensor);
              previewRgba = preview.toRgba8888();
              previewWidth = preview.width;
              previewHeight = preview.height;
              previewStatus = 'ready';
            } else if (step >= 4) {
              previewStatus = 'unavailable';
            }
          } else if (step >= 4) {
            previewStatus = 'unavailable';
          }
        } else if (step >= 4) {
          previewStatus = 'unavailable';
        }

        port.send({
          'type': 'progress',
          'step': step,
          'steps': steps,
          'time': stepSeconds,
          'samplePass': samplePass,
          'stage': stage,
          'previewRgba': previewRgba,
          'previewWidth': previewWidth,
          'previewHeight': previewHeight,
          'previewStatus': previewStatus,
        });
      } else {
        port.send({
          'type': 'stage',
          'stage': stage,
          'detail': detail,
          'unit': unit,
          'completed': value.completed,
          'total': value.total,
        });
      }
    } catch (error) {
      // Never let a Dart exception cross the native callback boundary, but
      // surface it to Flutter instead of silently losing all diagnostics.
      try {
        port.send({
          'type': 'preview_error',
          'step': step,
          'steps': steps,
          'time': stepSeconds,
          'message': error.toString(),
        });
      } catch (_) {
        // The receiving isolate may already be shutting down.
      }
    }
  }

  NativeEngineV2._(this._lib) {
    _ctxOptions = _lib.lookupFunction<Pointer<Void> Function(),
        Pointer<Void> Function()>('sd_ctx_opt_create');
    _imageOptions = _lib.lookupFunction<Pointer<Void> Function(),
        Pointer<Void> Function()>('sd_img_gen_opt_create');
    _upscalerOptions = _lib.lookupFunction<Pointer<Void> Function(),
        Pointer<Void> Function()>('sd_upscaler_opt_create');
    _upscaleOptions = _lib.lookupFunction<Pointer<Void> Function(),
        Pointer<Void> Function()>('sd_upscale_opt_create');
    _optFree = _lib.lookupFunction<Void Function(Pointer<Void>),
        void Function(Pointer<Void>)>('sd_opt_free');
    _setString = _lib.lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>),
        int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>)>(
      'sd_opt_set_string',
    );
    _setInt = _lib.lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Utf8>, Int64),
        int Function(Pointer<Void>, Pointer<Utf8>, int)>('sd_opt_set_int');
    _setFloat = _lib.lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Utf8>, Double),
        int Function(Pointer<Void>, Pointer<Utf8>, double)>('sd_opt_set_float');
    _setBool = _lib.lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Utf8>, Bool),
        int Function(Pointer<Void>, Pointer<Utf8>, bool)>('sd_opt_set_bool');
    _setLoras = _lib.lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Utf8>, Pointer<_SdLora>, UintPtr),
        int Function(Pointer<Void>, Pointer<Utf8>, Pointer<_SdLora>, int)>(
      'sd_opt_set_loras',
    );
    _setEmbeddings = _lib.lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Utf8>, Pointer<_SdEmbedding>, UintPtr),
        int Function(Pointer<Void>, Pointer<Utf8>, Pointer<_SdEmbedding>, int)>(
      'sd_opt_set_embeddings',
    );
    _setTensor = _lib.lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Utf8>, Pointer<Void>),
        int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Void>)>(
      'sd_opt_set_tensor',
    );
    _tensorCreate = _lib.lookupFunction<
        Pointer<Void> Function(
          Int32,
          UintPtr,
          Pointer<Int64>,
          Pointer<Void>,
          UintPtr,
        ),
        Pointer<Void> Function(
          int,
          int,
          Pointer<Int64>,
          Pointer<Void>,
          int,
        )>('sd_tensor_create');
    _tensorFree = _lib.lookupFunction<Void Function(Pointer<Void>),
        void Function(Pointer<Void>)>('sd_tensor_free');
    _ctxCreate = _lib.lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Pointer<Void>>),
        int Function(Pointer<Void>, Pointer<Pointer<Void>>)>(
      'sd_ctx_create',
    );
    _ctxFree = _lib.lookupFunction<Void Function(Pointer<Void>),
        void Function(Pointer<Void>)>('sd_ctx_free');
    _ctxPreloadModels = _lib.lookupFunction<
        Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>(
      'sd_ctx_preload_models',
    );
    _upscalerCreate = _lib.lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Pointer<Void>>),
        int Function(Pointer<Void>, Pointer<Pointer<Void>>)>(
      'sd_upscaler_create',
    );
    _upscalerFree = _lib.lookupFunction<Void Function(Pointer<Void>),
        void Function(Pointer<Void>)>('sd_upscaler_free');
    _upscaleNative = _lib.lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Void>, Pointer<Pointer<Void>>),
        int Function(Pointer<Void>, Pointer<Void>, Pointer<Pointer<Void>>)>(
      'sd_upscale',
    );
    _upscalerGetScale = _lib.lookupFunction<Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)>('sd_upscaler_get_scale');
    _ctxSetProgressCallback = _lib.lookupFunction<
        Int32 Function(
          Pointer<Void>,
          Pointer<NativeFunction<_SdProgressNative>>,
          Pointer<Void>,
          Pointer<_SdProgressOptions>,
        ),
        int Function(
          Pointer<Void>,
          Pointer<NativeFunction<_SdProgressNative>>,
          Pointer<Void>,
          Pointer<_SdProgressOptions>,
        )>('sd_ctx_set_progress_callback');
    _cancelGeneration = _lib.lookupFunction<
        Void Function(Pointer<Void>, Int32),
        void Function(Pointer<Void>, int)>('sd_cancel_generation');
    _generateNative = _lib.lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Void>, Pointer<Pointer<Void>>),
        int Function(Pointer<Void>, Pointer<Void>, Pointer<Pointer<Void>>)>(
      'sd_generate_image',
    );
    _resultFree = _lib.lookupFunction<Void Function(Pointer<Void>),
        void Function(Pointer<Void>)>('sd_result_free');
    _lastError = _lib.lookupFunction<Pointer<Utf8> Function(),
        Pointer<Utf8> Function()>('sd_get_last_error');
    _imageCount = _lib.lookupFunction<UintPtr Function(Pointer<Void>),
        int Function(Pointer<Void>)>('sd_result_get_image_count');
    _resultImage = _lib.lookupFunction<
        Pointer<Void> Function(Pointer<Void>, UintPtr),
        Pointer<Void> Function(Pointer<Void>, int)>('sd_result_get_image');
    _tensorType = _lib.lookupFunction<Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)>('sd_tensor_type');
    _tensorRank = _lib.lookupFunction<UintPtr Function(Pointer<Void>),
        int Function(Pointer<Void>)>('sd_tensor_rank');
    _tensorDim = _lib.lookupFunction<
        Int64 Function(Pointer<Void>, UintPtr),
        int Function(Pointer<Void>, int)>('sd_tensor_dim');
    _tensorBytes = _lib.lookupFunction<UintPtr Function(Pointer<Void>),
        int Function(Pointer<Void>)>('sd_tensor_byte_size');
    _tensorData = _lib.lookupFunction<Pointer<Void> Function(Pointer<Void>),
        Pointer<Void> Function(Pointer<Void>)>('sd_tensor_data');
    _listDevices = _lib.lookupFunction<
        UintPtr Function(Pointer<Utf8>, UintPtr),
        int Function(Pointer<Utf8>, int)>('sd_list_devices');
    _deviceMemory = _lib.lookupFunction<
        Bool Function(Pointer<Utf8>, Pointer<UintPtr>, Pointer<UintPtr>),
        bool Function(Pointer<Utf8>, Pointer<UintPtr>, Pointer<UintPtr>)>(
      'sd_device_memory',
    );
    _systemInfo = _lib.lookupFunction<Pointer<Utf8> Function(),
        Pointer<Utf8> Function()>('sd_get_system_info');
    _nnapiSiluResetStats = _lib.lookupFunction<Void Function(), void Function()>(
      'sd_nnapi_silu_reset_stats',
    );
    _nnapiSiluStatsJson = _lib.lookupFunction<Pointer<Utf8> Function(),
        Pointer<Utf8> Function()>('sd_nnapi_silu_stats_json');
  }

  static const int minimumAndroidApiLevel = 29;

  /// Open the separately packaged V2 library only after the host has checked
  /// Build.VERSION.SDK_INT. V2's FFmpeg helper references posix_spawn APIs
  /// that are unavailable below Android API 28.
  factory NativeEngineV2.open(
    String libraryPath, {
    required int androidApiLevel,
  }) {
    if (androidApiLevel < minimumAndroidApiLevel) {
      throw UnsupportedError(
        'Native Engine V2 requires Android API $minimumAndroidApiLevel or newer; '
        'this device reports API $androidApiLevel.',
      );
    }
    return NativeEngineV2._(DynamicLibrary.open(libraryPath));
  }

  final DynamicLibrary _lib;
  late final Pointer<Void> Function() _ctxOptions;
  late final Pointer<Void> Function() _imageOptions;
  late final Pointer<Void> Function() _upscalerOptions;
  late final Pointer<Void> Function() _upscaleOptions;
  late final void Function(Pointer<Void>) _optFree;
  late final int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>)
      _setString;
  late final int Function(Pointer<Void>, Pointer<Utf8>, int) _setInt;
  late final int Function(Pointer<Void>, Pointer<Utf8>, double) _setFloat;
  late final int Function(Pointer<Void>, Pointer<Utf8>, bool) _setBool;
  late final int Function(Pointer<Void>, Pointer<Utf8>, Pointer<_SdLora>, int) _setLoras;
  late final int Function(Pointer<Void>, Pointer<Utf8>, Pointer<_SdEmbedding>, int) _setEmbeddings;
  late final int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Void>) _setTensor;
  late final Pointer<Void> Function(int, int, Pointer<Int64>, Pointer<Void>, int) _tensorCreate;
  late final void Function(Pointer<Void>) _tensorFree;
  late final int Function(Pointer<Utf8>, int) _listDevices;
  late final int Function(Pointer<Void>, Pointer<Pointer<Void>>) _ctxCreate;
  late final void Function(Pointer<Void>) _ctxFree;
  late final int Function(Pointer<Void>) _ctxPreloadModels;
  late final int Function(Pointer<Void>, Pointer<Pointer<Void>>) _upscalerCreate;
  late final void Function(Pointer<Void>) _upscalerFree;
  late final int Function(Pointer<Void>, Pointer<Void>, Pointer<Pointer<Void>>) _upscaleNative;
  late final int Function(Pointer<Void>) _upscalerGetScale;
  late final int Function(
    Pointer<Void>,
    Pointer<NativeFunction<_SdProgressNative>>,
    Pointer<Void>,
    Pointer<_SdProgressOptions>,
  ) _ctxSetProgressCallback;
  late final void Function(Pointer<Void>, int) _cancelGeneration;
  late final int Function(Pointer<Void>, Pointer<Void>, Pointer<Pointer<Void>>)
      _generateNative;
  late final void Function(Pointer<Void>) _resultFree;
  late final Pointer<Utf8> Function() _lastError;
  late final int Function(Pointer<Void>) _imageCount;
  late final Pointer<Void> Function(Pointer<Void>, int) _resultImage;
  late final int Function(Pointer<Void>) _tensorType;
  late final int Function(Pointer<Void>) _tensorRank;
  late final int Function(Pointer<Void>, int) _tensorDim;
  late final int Function(Pointer<Void>) _tensorBytes;
  late final Pointer<Void> Function(Pointer<Void>) _tensorData;
  late final bool Function(
    Pointer<Utf8>,
    Pointer<UintPtr>,
    Pointer<UintPtr>,
  ) _deviceMemory;
  late final Pointer<Utf8> Function() _systemInfo;
  late final void Function() _nnapiSiluResetStats;
  late final Pointer<Utf8> Function() _nnapiSiluStatsJson;

  Never _fail(String operation, int status) {
    final pointer = _lastError();
    final detail = pointer.address == 0
        ? 'No native diagnostic was supplied.'
        : pointer.toDartString();
    throw NativeEngineV2Exception(operation, status, detail);
  }

  void _check(String operation, int status) {
    if (status != 0) _fail(operation, status);
  }

  Pointer<Utf8> _str(String value) =>
      value.toNativeUtf8(allocator: calloc);

  /// Return the exact device names accepted by the pinned native C API.
  /// Each row has the form `name<TAB>description`.
  List<NativeEngineV2Device> listDevices() {
    final requiredBytes = _listDevices(nullptr.cast<Utf8>(), 0);
    if (requiredBytes <= 0) return const <NativeEngineV2Device>[];
    final buffer = calloc<Uint8>(requiredBytes + 1);
    try {
      final written = _listDevices(buffer.cast<Utf8>(), requiredBytes + 1);
      if (written > requiredBytes) {
        throw StateError('Native device list grew while it was being read.');
      }
      final text = buffer.cast<Utf8>().toDartString();
      return text
          .split(String.fromCharCode(10))
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .map((line) {
        final separator = line.indexOf(String.fromCharCode(9));
        if (separator < 1) {
          return NativeEngineV2Device(name: line, description: '');
        }
        return NativeEngineV2Device(
          name: line.substring(0, separator).trim(),
          description: line.substring(separator + 1).trim(),
        );
      }).toList(growable: false);
    } finally {
      calloc.free(buffer);
    }
  }

  /// Native device/system summary reported by the pinned backend build.
  /// This is diagnostic metadata, not a per-core CPU or GPU utilization metric.
  String get systemInfo {
    final pointer = _systemInfo();
    return pointer.address == 0 ? '' : pointer.toDartString();
  }

  /// Reset per-generation statistics from the experimental Tensor G2 NNAPI kernel.
  void resetNnapiSiluStats() => _nnapiSiluResetStats();

  /// Statistics from the last completed V2 generation's NNAPI SiLU offload.
  String get nnapiSiluStatsJson {
    final pointer = _nnapiSiluStatsJson();
    return pointer.address == 0 ? '' : pointer.toDartString();
  }

  /// Query backend-reported device memory. Vulkan values can be estimates when
  /// the driver does not expose VK_EXT_memory_budget; null means the device name
  /// was not found by the native backend.
  NativeEngineV2DeviceMemory? deviceMemory(String deviceName) {
    final normalizedName = deviceName.trim();
    if (normalizedName.isEmpty) {
      throw ArgumentError.value(deviceName, 'deviceName', 'Cannot be empty.');
    }
    final name = _str(normalizedName);
    final freeBytes = calloc<UintPtr>();
    final totalBytes = calloc<UintPtr>();
    try {
      if (!_deviceMemory(name, freeBytes, totalBytes)) return null;
      return NativeEngineV2DeviceMemory(
        freeBytes: freeBytes.value,
        totalBytes: totalBytes.value,
      );
    } finally {
      calloc.free(totalBytes);
      calloc.free(freeBytes);
      calloc.free(name);
    }
  }

  void _putString(Pointer<Void> options, String key, String value) {
    final k = _str(key);
    final v = _str(value);
    try {
      _check('Set $key', _setString(options, k, v));
    } finally {
      calloc.free(v);
      calloc.free(k);
    }
  }

  void _putInt(Pointer<Void> options, String key, int value) {
    final k = _str(key);
    try {
      _check('Set $key', _setInt(options, k, value));
    } finally {
      calloc.free(k);
    }
  }

  void _putFloat(Pointer<Void> options, String key, double value) {
    if (!value.isFinite) {
      throw ArgumentError.value(value, key, 'Must be finite.');
    }
    final k = _str(key);
    try {
      _check('Set $key', _setFloat(options, k, value));
    } finally {
      calloc.free(k);
    }
  }

  void _putBool(Pointer<Void> options, String key, bool value) {
    final k = _str(key);
    try {
      _check('Set $key', _setBool(options, k, value));
    } finally {
      calloc.free(k);
    }
  }

  /// Set the model's textual-inversion embedding list. The native options
  /// object copies names and paths before this helper releases its temporary data.
  void _putEmbeddings(
    Pointer<Void> options,
    List<NativeEngineV2Embedding> embeddings,
  ) {
    if (embeddings.isEmpty) return;
    final key = _str('embeddings');
    final values = calloc<_SdEmbedding>(embeddings.length);
    try {
      for (var i = 0; i < embeddings.length; i++) {
        final embedding = embeddings[i];
        if (embedding.name.trim().isEmpty || embedding.path.trim().isEmpty) {
          throw ArgumentError('Embedding name and path cannot be empty.');
        }
        values[i]
          ..name = _str(embedding.name)
          ..path = _str(embedding.path);
      }
      _check(
        'Set textual-inversion embeddings',
        _setEmbeddings(options, key, values, embeddings.length),
      );
    } finally {
      for (var i = 0; i < embeddings.length; i++) {
        if (values[i].name.address != 0) calloc.free(values[i].name);
        if (values[i].path.address != 0) calloc.free(values[i].path);
      }
      calloc.free(values);
      calloc.free(key);
    }
  }

  /// Set per-request LoRA weights. The native options object copies paths
  /// and values, so the temporary strings and descriptors can be freed.
  void _putLoras(Pointer<Void> options, List<NativeEngineV2Lora> loras) {
    if (loras.isEmpty) return;
    final key = _str('loras');
    final values = calloc<_SdLora>(loras.length);
    try {
      for (var i = 0; i < loras.length; i++) {
        final lora = loras[i];
        if (lora.path.trim().isEmpty || !lora.multiplier.isFinite) {
          throw ArgumentError('LoRA path must be non-empty and multiplier finite.');
        }
        values[i]
          ..isHighNoise = lora.isHighNoise
          ..multiplier = lora.multiplier
          ..path = _str(lora.path);
      }
      _check('Set LoRA weights', _setLoras(options, key, values, loras.length));
    } finally {
      for (var i = 0; i < loras.length; i++) {
        if (values[i].path.address != 0) calloc.free(values[i].path);
      }
      calloc.free(values);
      calloc.free(key);
    }
  }

  /// Create a native U8 image tensor, set it on the options object, then
  /// release the caller's tensor reference. The options object retains it.
  void _putImageTensor(
    Pointer<Void> options,
    String key, {
    required Uint8List bytes,
    required int width,
    required int height,
    required int channels,
  }) {
    if (width < 1 || height < 1 || channels < 1 || channels > 4) {
      throw ArgumentError('Invalid $key dimensions or channel count.');
    }
    final expectedBytes = width * height * channels;
    if (bytes.length != expectedBytes) {
      throw ArgumentError(
        '$key requires $expectedBytes bytes for $width x $height x $channels, '
        'received ${bytes.length}.',
      );
    }

    final shape = calloc<Int64>(3);
    final pixels = calloc<Uint8>(expectedBytes);
    final tensorKey = _str(key);
    Pointer<Void> tensor = nullptr;
    try {
      shape[0] = channels;
      shape[1] = width;
      shape[2] = height;
      pixels.asTypedList(expectedBytes).setAll(0, bytes);

      tensor = _tensorCreate(
        1, // SD_TENSOR_U8
        3,
        shape,
        pixels.cast<Void>(),
        expectedBytes,
      );
      if (tensor.address == 0) {
        final detail = _lastError();
        throw StateError(
          detail.address == 0
              ? 'Could not create $key tensor.'
              : detail.toDartString(),
        );
      }

      // sd_opt_set_tensor retains the tensor on success. Free our original
      // handle in finally, irrespective of setter outcome.
      _check(
        'Set $key tensor',
        _setTensor(options, tensorKey, tensor),
      );
    } finally {
      if (tensor.address != 0) _tensorFree(tensor);
      calloc.free(tensorKey);
      calloc.free(pixels);
      calloc.free(shape);
    }
  }

  /// Creates an opaque, lazy model context.
  /// Run this and generation from a worker isolate, not the UI isolate.
  NativeEngineV2Context loadModel({
    required String modelPath,
    int threads = 4,
    String? backend,
    bool isDiffusionModelType = false,
    String? clipLPath,
    String? clipGPath,
    String? t5xxlPath,
    String? vaePath,
    String? taesdPath,
    String? controlNetPath,
    String weightType = 'auto',
    String? paramsBackend,
    bool flashAttention = false,
    bool diffusionFlashAttention = false,
    bool lowMemoryVulkanProfile = true,
    bool directVaeConvolution = false,
    SendPort? progressPort,
    List<NativeEngineV2Embedding> embeddings = const [],
    bool preloadModels = true,
    bool livePreviewEnabled = true,
    int livePreviewInterval = 4,
  }) {
    if (modelPath.trim().isEmpty) {
      throw ArgumentError.value(modelPath, 'modelPath', 'Cannot be empty.');
    }
    if (threads < 1 || threads > 64) {
      throw RangeError.range(threads, 1, 64, 'threads');
    }

    NativeEngineV2Device? selectedDevice;
    if (backend != null) {
      final requested = backend.toLowerCase();
      if (!requested.startsWith('cpu') && !requested.startsWith('vulkan')) {
        throw ArgumentError.value(
          backend,
          'backend',
          'Only CPU and Vulkan devices are supported by this Pixel Edition V2 build.',
        );
      }
      for (final device in listDevices()) {
        final name = device.name.toLowerCase();
        final matches = requested == 'vulkan'
            ? name.startsWith('vulkan')
            : requested == 'cpu'
                ? name.startsWith('cpu')
                : name == requested;
        if (matches) {
          selectedDevice = device;
          break;
        }
      }
    } else {
      final devices = listDevices();
      for (final device in devices) {
        if (device.name.toLowerCase().startsWith('vulkan')) {
          selectedDevice = device;
          break;
        }
      }
      if (selectedDevice == null) {
        for (final device in devices) {
          if (device.name.toLowerCase() == 'cpu') {
            selectedDevice = device;
            break;
          }
        }
      }
    }
    if (selectedDevice == null) {
      final names = listDevices().map((device) => device.name).join(', ');
      throw ArgumentError(
        backend == null
            ? 'No Vulkan or CPU device was found. Available devices: $names'
            : 'Backend device "$backend" is unavailable. Available devices: $names',
      );
    }
    final resolvedBackend = selectedDevice.name;
    final memoryProfile = NativeEngineV2MemoryProfile.resolve(
      backend: resolvedBackend,
      enabled: lowMemoryVulkanProfile,
      directVaeConvolution: directVaeConvolution,
    );

    final options = _ctxOptions();
    if (options.address == 0) {
      throw StateError('Could not allocate native model options.');
    }
    final out = calloc<Pointer<Void>>();
    out.value = nullptr;
    Pointer<Void> context = nullptr;
    try {
      _putString(
        options,
        isDiffusionModelType ? 'diffusion_model_path' : 'model_path',
        modelPath,
      );
      _putString(options, 'backend', resolvedBackend);
      if (memoryProfile.useFlashAttention) {
        // Unsupported Vulkan attention kernels fall back to ordinary attention.
        _putString(options, 'attn_type', 'auto,diffusion=flash');
      }
      if (memoryProfile.useLiveVramBudget) {
        // "0" asks the native planner to use current backend-reported free VRAM.
        _putString(options, 'max_vram', '0');
      }
      final segmentedMode = memoryProfile.segmentedComputeMode;
      if (segmentedMode != null) {
        // Keep the upstream memory-aware planner; forcing "on" can add extra
        // GPU submissions and reduce throughput on workloads that fit at once.
        _putString(options, 'segmented_compute', segmentedMode);
      }
      if (memoryProfile.useDirectVaeConvolution) {
        _putString(options, 'conv_direct_mode', 'auto,vae=on');
      }
      _putInt(options, 'n_threads', threads);
      if (clipLPath != null && clipLPath.isNotEmpty) {
        _putString(options, 'clip_l_path', clipLPath);
      }
      if (clipGPath != null && clipGPath.isNotEmpty) {
        _putString(options, 'clip_g_path', clipGPath);
      }
      if (t5xxlPath != null && t5xxlPath.isNotEmpty) {
        _putString(options, 't5xxl_path', t5xxlPath);
      }
      if (vaePath != null && vaePath.isNotEmpty) {
        _putString(options, 'vae_path', vaePath);
      }
      if (taesdPath != null && taesdPath.isNotEmpty) {
        _putString(options, 'taesd_path', taesdPath);
      }
      if (controlNetPath != null && controlNetPath.isNotEmpty) {
        _putString(options, 'control_net_path', controlNetPath);
      }
      if (weightType.isNotEmpty && weightType.toLowerCase() != 'auto') {
        _putString(options, 'wtype', weightType);
      }
      if (paramsBackend != null && paramsBackend.isNotEmpty) {
        _putString(options, 'params_backend', paramsBackend);
      }
      if (flashAttention) _putBool(options, 'flash_attn', true);
      if (diffusionFlashAttention) {
        _putBool(options, 'diffusion_flash_attn', true);
      }
      _putEmbeddings(options, embeddings);
      final status = _ctxCreate(options, out);
      if (status != 0) _fail('Create model context', status);
      context = out.value;
      if (context.address == 0) {
        throw StateError('sd_ctx_create returned a null context.');
      }
      final loadedContext = NativeEngineV2Context._(
        this,
        context,
        resolvedBackend,
        memoryProfile.forceVaeTiling,
      );
      if (progressPort != null) {
        _progressPort = progressPort;
        _progressEngine = this;
        loadedContext._registerProgressCallback(
          livePreviewEnabled: livePreviewEnabled,
          previewInterval: livePreviewInterval,
        );
      }
      if (preloadModels) loadedContext.preloadModels();
      return loadedContext;
    } catch (_) {
      if (context.address != 0) {
        try {
          _ctxSetProgressCallback(
            context,
            nullptr.cast<NativeFunction<_SdProgressNative>>(),
            nullptr,
            nullptr,
          );
        } catch (_) {
          // Preserve the original model-load failure.
        }
        _ctxFree(context);
      }
      NativeEngineV2._progressPort = null;
      NativeEngineV2._progressEngine = null;
      rethrow;
    } finally {
      calloc.free(out);
      _optFree(options);
    }
  }

  /// Create an isolated V2 upscaler context. Use it from a worker isolate.
  NativeEngineV2Upscaler loadUpscaler({
    required String modelPath,
    int threads = 4,
    String? backend,
    int tileSize = 128,
    bool convDirect = false,
  }) {
    if (modelPath.trim().isEmpty) {
      throw ArgumentError.value(modelPath, 'modelPath', 'Cannot be empty.');
    }
    if (threads < 1 || threads > 64) {
      throw RangeError.range(threads, 1, 64, 'threads');
    }
    if (tileSize < 0 || tileSize > 4096) {
      throw RangeError.range(tileSize, 0, 4096, 'tileSize');
    }

    final devices = listDevices();
    NativeEngineV2Device? selectedDevice;
    if (backend != null) {
      final requested = backend.toLowerCase();
      if (!requested.startsWith('cpu') && !requested.startsWith('vulkan')) {
        throw ArgumentError.value(
          backend,
          'backend',
          'Only CPU and Vulkan devices are supported by this Pixel Edition V2 build.',
        );
      }
      for (final device in devices) {
        final name = device.name.toLowerCase();
        final matches = requested == 'vulkan'
            ? name.startsWith('vulkan')
            : requested == 'cpu'
                ? name.startsWith('cpu')
                : name == requested;
        if (matches) {
          selectedDevice = device;
          break;
        }
      }
    } else {
      for (final device in devices) {
        if (device.name.toLowerCase().startsWith('vulkan')) {
          selectedDevice = device;
          break;
        }
      }
      selectedDevice ??= devices.cast<NativeEngineV2Device?>().firstWhere(
            (device) => device!.name.toLowerCase().startsWith('cpu'),
            orElse: () => null,
          );
    }
    if (selectedDevice == null) {
      throw StateError(
        'No requested upscaler backend was found. Devices: '
        '${devices.map((device) => device.name).join(', ')}',
      );
    }

    final options = _upscalerOptions();
    if (options.address == 0) {
      throw StateError('Could not allocate V2 upscaler options.');
    }
    final out = calloc<Pointer<Void>>();
    out.value = nullptr;
    Pointer<Void> context = nullptr;
    try {
      _putString(options, 'model_path', modelPath);
      _putString(options, 'backend', selectedDevice.name);
      _putInt(options, 'n_threads', threads);
      if (tileSize > 0) _putInt(options, 'tile_size', tileSize);
      if (convDirect) _putBool(options, 'conv_direct', true);
      final status = _upscalerCreate(options, out);
      if (status != 0) _fail('Create V2 upscaler', status);
      context = out.value;
      if (context.address == 0) {
        throw StateError('sd_upscaler_create returned a null context.');
      }
      final scale = _upscalerGetScale(context);
      return NativeEngineV2Upscaler._(this, context, scale, selectedDevice.name);
    } catch (_) {
      if (context.address != 0) _upscalerFree(context);
      rethrow;
    } finally {
      calloc.free(out);
      _optFree(options);
    }
  }

  List<NativeEngineV2Image> _runUpscale(
    Pointer<Void> upscaler, {
    required Uint8List imageData,
    required int width,
    required int height,
    int channels = 3,
  }) {
    final options = _upscaleOptions();
    if (options.address == 0) {
      throw StateError('Could not allocate V2 upscale options.');
    }
    final out = calloc<Pointer<Void>>();
    out.value = nullptr;
    Pointer<Void> result = nullptr;
    try {
      _putImageTensor(
        options,
        'image',
        bytes: imageData,
        width: width,
        height: height,
        channels: channels,
      );
      final status = _upscaleNative(upscaler, options, out);
      if (status != 0) _fail('Upscale image', status);
      result = out.value;
      if (result.address == 0) {
        throw StateError('sd_upscale returned a null result.');
      }
      final count = _imageCount(result);
      if (count != 1) {
        throw StateError('V2 upscaler returned $count images; expected one.');
      }
      return <NativeEngineV2Image>[_copyImage(result, 0)];
    } finally {
      if (result.address != 0) _resultFree(result);
      calloc.free(out);
      _optFree(options);
    }
  }

  List<NativeEngineV2Image> _generate(
    Pointer<Void> context, {
    required String prompt,
    String negativePrompt = '',
    required int width,
    required int height,
    int seed = -1,
    int steps = 20,
    int batchCount = 1,
    String? sampler,
    String? scheduler,
    double? cfg,
    double? distilledGuidance,
    double? eta,
    int? clipSkip,
    bool vaeTiling = false,
    String? cacheMode,
    double? cacheThreshold,
    double? cacheStartPercent,
    double? cacheEndPercent,
    double? cacheErrorDecayRate,
    bool? cacheUseRelativeThreshold,
    bool? cacheResetErrorOnCompute,
    List<NativeEngineV2Lora> loras = const [],
    Uint8List? initImageData,
    int? initImageWidth,
    int? initImageHeight,
    int initImageChannels = 3,
    Uint8List? maskImageData,
    int? maskImageWidth,
    int? maskImageHeight,
    Uint8List? controlImageData,
    int? controlImageWidth,
    int? controlImageHeight,
    double strength = 0.75,
    double controlStrength = 0.9,
    String? controlType,
  }) {
    if (prompt.trim().isEmpty) {
      throw ArgumentError.value(prompt, 'prompt', 'Cannot be empty.');
    }
    if (width < 64 || height < 64 || width > 4096 || height > 4096) {
      throw RangeError('Image dimensions must be between 64 and 4096.');
    }
    if (steps < 1 || steps > 250) {
      throw RangeError.range(steps, 1, 250, 'steps');
    }
    if (batchCount < 1 || batchCount > 16) {
      throw RangeError.range(batchCount, 1, 16, 'batchCount');
    }
    if (maskImageData != null && initImageData == null) {
      throw ArgumentError('mask_image requires an init_image.');
    }
    if (initImageData != null) {
      if (initImageWidth == null || initImageHeight == null) {
        throw ArgumentError('Initial image width and height are required.');
      }
      if (maskImageData != null &&
          (maskImageWidth != initImageWidth ||
              maskImageHeight != initImageHeight)) {
        throw ArgumentError('Mask dimensions must match the initial image.');
      }
    }
    if (controlImageData != null &&
        (controlImageWidth == null || controlImageHeight == null)) {
      throw ArgumentError('Control image width and height are required.');
    }
    if (!strength.isFinite || strength < 0 || strength > 1) {
      throw RangeError.range(strength, 0, 1, 'strength');
    }
    if (!controlStrength.isFinite || controlStrength < 0) {
      throw RangeError('controlStrength must be finite and non-negative.');
    }

    final options = _imageOptions();
    if (options.address == 0) {
      throw StateError('Could not allocate image-generation options.');
    }
    final out = calloc<Pointer<Void>>();
    out.value = nullptr;
    Pointer<Void> result = nullptr;
    try {
      _putString(options, 'prompt', prompt);
      _putLoras(options, loras);
      if (negativePrompt.isNotEmpty) {
        _putString(options, 'negative_prompt', negativePrompt);
      }
      if (initImageData != null) {
        _putImageTensor(
          options,
          'init_image',
          bytes: initImageData,
          width: initImageWidth!,
          height: initImageHeight!,
          channels: initImageChannels,
        );
        _putFloat(options, 'strength', strength);
      }
      if (maskImageData != null) {
        _putImageTensor(
          options,
          'mask_image',
          bytes: maskImageData,
          width: maskImageWidth!,
          height: maskImageHeight!,
          channels: 1,
        );
      }
      if (controlImageData != null) {
        _putImageTensor(
          options,
          'control_image',
          bytes: controlImageData,
          width: controlImageWidth!,
          height: controlImageHeight!,
          channels: 3,
        );
        _putFloat(options, 'control_strength', controlStrength);
        if (controlType != null && controlType.isNotEmpty) {
          _putString(options, 'control_type', controlType);
        }
      }
      _putInt(options, 'width', width);
      _putInt(options, 'height', height);
      _putInt(options, 'seed', seed);
      _putInt(options, 'sample.steps', steps);
      _putInt(options, 'batch_count', batchCount);
      if (sampler != null && sampler.isNotEmpty) {
        _putString(options, 'sample.method', sampler);
      }
      if (scheduler != null && scheduler.isNotEmpty) {
        _putString(options, 'sample.scheduler', scheduler);
      }
      if (vaeTiling) _putBool(options, 'vae_tiling.enabled', true);
      if (cfg != null) _putFloat(options, 'sample.guidance.txt_cfg', cfg);
      if (distilledGuidance != null) {
        _putFloat(
          options,
          'sample.guidance.distilled_guidance',
          distilledGuidance,
        );
      }
      if (eta != null) _putFloat(options, 'sample.eta', eta);
      if (clipSkip != null) _putInt(options, 'clip_skip', clipSkip);

      const supportedCacheModes = <String>{
        'disabled',
        'easycache',
        'ucache',
        'dbcache',
        'taylorseer',
        'cache_dit',
        'spectrum',
      };
      if (cacheMode != null && !supportedCacheModes.contains(cacheMode)) {
        throw ArgumentError.value(cacheMode, 'cacheMode', 'Unsupported cache mode.');
      }
      if (cacheMode != null && cacheMode != 'disabled') {
        _putString(options, 'cache.mode', cacheMode);
      }
      if (cacheThreshold != null) {
        _putFloat(options, 'cache.residual_diff_threshold', cacheThreshold);
      }
      if (cacheStartPercent != null) {
        _putFloat(options, 'cache.start_percent', cacheStartPercent);
      }
      if (cacheEndPercent != null) {
        _putFloat(options, 'cache.end_percent', cacheEndPercent);
      }
      if (cacheErrorDecayRate != null) {
        _putFloat(options, 'cache.error_decay_rate', cacheErrorDecayRate);
      }
      if (cacheUseRelativeThreshold != null) {
        _putBool(options, 'cache.use_relative_threshold', cacheUseRelativeThreshold);
      }
      if (cacheResetErrorOnCompute != null) {
        _putBool(options, 'cache.reset_error_on_compute', cacheResetErrorOnCompute);
      }

      _cancelGeneration(context, 2); // SD_CANCEL_RESET before a fresh request.
      final status = _generateNative(context, options, out);
      if (status != 0) _fail('Generate image', status);
      result = out.value;
      if (result.address == 0) {
        throw StateError('sd_generate_image returned a null result.');
      }
      final count = _imageCount(result);
      if (count < 1) {
        throw StateError('Generation returned no images.');
      }
      return List.generate(
        count,
        (index) => _copyImage(result, index),
        growable: false,
      );
    } finally {
      if (result.address != 0) _resultFree(result);
      calloc.free(out);
      _optFree(options);
    }
  }

  NativeEngineV2Image _copyImage(Pointer<Void> result, int index) {
    final tensor = _resultImage(result, index);
    if (tensor.address == 0) {
      throw StateError('Native result image $index is null.');
    }
    return _copyImageTensor(tensor);
  }

  /// Copies a borrowed U8 RGB(A) tensor while the native owner is still alive.
  NativeEngineV2Image _copyImageTensor(Pointer<Void> tensor) {
    if (tensor.address == 0) {
      throw StateError('Native image tensor is null.');
    }
    final type = _tensorType(tensor);
    final rank = _tensorRank(tensor);
    if (type != 1 || rank != 3) {
      throw FormatException('Expected U8 image tensor rank 3; got type=$type rank=$rank.');
    }

    // Pinned upstream API documents image tensor dimensions as [C, W, H].
    final channels = _tensorDim(tensor, 0);
    final width = _tensorDim(tensor, 1);
    final height = _tensorDim(tensor, 2);
    final byteCount = _tensorBytes(tensor);
    if ((channels != 1 && channels != 3 && channels != 4) ||
        width < 1 ||
        height < 1 ||
        byteCount != channels * width * height) {
      throw const FormatException('Invalid native image tensor shape or byte count.');
    }
    final data = _tensorData(tensor);
    if (data.address == 0) throw StateError('Native image data is null.');

    // Copy now: tensor data is borrowed and expires when sd_result_free runs.
    final bytes = Uint8List.fromList(
      data.cast<Uint8>().asTypedList(byteCount),
    );
    return NativeEngineV2Image(
      width: width,
      height: height,
      channels: channels,
      bytes: bytes,
    );
  }
}

/// Owns one V2 standalone upscaler context.
class NativeEngineV2Upscaler {
  NativeEngineV2Upscaler._(
    this._engine,
    this._context,
    this.scale,
    this.backend,
  );

  final NativeEngineV2 _engine;
  final int scale;
  final String backend;
  Pointer<Void> _context;

  bool get isClosed => _context.address == 0;

  List<NativeEngineV2Image> upscale({
    required Uint8List imageData,
    required int width,
    required int height,
    int channels = 3,
  }) {
    if (isClosed) throw StateError('Native V2 upscaler is closed.');
    return _engine._runUpscale(
      _context,
      imageData: imageData,
      width: width,
      height: height,
      channels: channels,
    );
  }

  void close() {
    if (isClosed) return;
    _engine._upscalerFree(_context);
    _context = nullptr;
  }
}

class NativeEngineV2Embedding {
  const NativeEngineV2Embedding({required this.name, required this.path});
  final String name;
  final String path;
}

class NativeEngineV2Lora {
  const NativeEngineV2Lora({
    required this.path,
    this.multiplier = 0.7,
    this.isHighNoise = false,
  });

  final String path;
  final double multiplier;
  final bool isHighNoise;
}

class NativeEngineV2Device {
  const NativeEngineV2Device({required this.name, required this.description});
  final String name;
  final String description;
}

/// Owns one V2 context. Close it when the loaded model is no longer needed.
class NativeEngineV2Context {
  NativeEngineV2Context._(
    this._engine,
    this._context,
    this.backend,
    this._forceVaeTiling,
  );

  final NativeEngineV2 _engine;
  final String backend;
  final bool _forceVaeTiling;
  Pointer<Void> _context;

  bool get isClosed => _context.address == 0;

  /// Load model components now so model-loading errors are reported before
  /// the UI marks the model as ready. This must only run while the context is idle.
  void preloadModels() {
    _ensureOpen();
    final status = _engine._ctxPreloadModels(_context);
    _engine._check('Preload model components', status);
  }

  void cancelGeneration({bool finishCurrentImage = false}) {
    _ensureOpen();
    // SD_CANCEL_ALL = 0; SD_CANCEL_NEW_LATENTS = 1.
    _engine._cancelGeneration(_context, finishCurrentImage ? 1 : 0);
  }

  void _registerProgressCallback({
    required bool livePreviewEnabled,
    required int previewInterval,
  }) {
    _ensureOpen();
    final options = calloc<_SdProgressOptions>();
    final previewMode =
        (livePreviewEnabled ? 'proj' : 'none').toNativeUtf8(allocator: calloc);
    try {
      options.ref.consoleProgress = false;
      options.ref.preview.mode = previewMode;
      options.ref.preview.interval =
          livePreviewEnabled ? previewInterval.clamp(1, 20).toInt() : 0;
      options.ref.preview.denoised = livePreviewEnabled;
      options.ref.preview.noisy = false;
      final callback =
          Pointer.fromFunction<_SdProgressNative>(NativeEngineV2._dispatchProgress);
      final status = _engine._ctxSetProgressCallback(
        _context,
        callback,
        nullptr,
        options,
      );
      _engine._check('Register generation progress callback', status);
    } finally {
      calloc.free(previewMode);
      calloc.free(options);
    }
  }

  void _clearProgressCallback() {
    if (isClosed) return;
    try {
      final nullCallback =
          nullptr.cast<NativeFunction<_SdProgressNative>>();
      final status = _engine._ctxSetProgressCallback(
        _context,
        nullCallback,
        nullptr,
        nullptr,
      );
      _engine._check('Clear generation progress callback', status);
    } finally {
      NativeEngineV2._progressPort = null;
      NativeEngineV2._progressEngine = null;
    }
  }

  List<NativeEngineV2Image> generateTextToImage({
    required String prompt,
    String negativePrompt = '',
    required int width,
    required int height,
    int seed = -1,
    int steps = 20,
    int batchCount = 1,
    String? sampler,
    String? scheduler,
    double? cfg,
    double? distilledGuidance,
    double? eta,
    int? clipSkip,
    bool vaeTiling = false,
    String? cacheMode,
    double? cacheThreshold,
    double? cacheStartPercent,
    double? cacheEndPercent,
    double? cacheErrorDecayRate,
    bool? cacheUseRelativeThreshold,
    bool? cacheResetErrorOnCompute,
    Uint8List? controlImageData,
    int? controlImageWidth,
    int? controlImageHeight,
    double controlStrength = 0.9,
    String? controlType,
    List<NativeEngineV2Lora> loras = const [],
  }) {
    _ensureOpen();
    return _engine._generate(
      _context,
      prompt: prompt,
      loras: loras,
      negativePrompt: negativePrompt,
      width: width,
      height: height,
      seed: seed,
      steps: steps,
      batchCount: batchCount,
      sampler: sampler,
      scheduler: scheduler,
      cfg: cfg,
      distilledGuidance: distilledGuidance,
      eta: eta,
      clipSkip: clipSkip,
      vaeTiling: vaeTiling || _forceVaeTiling,
      cacheMode: cacheMode,
      cacheThreshold: cacheThreshold,
      cacheStartPercent: cacheStartPercent,
      cacheEndPercent: cacheEndPercent,
      cacheErrorDecayRate: cacheErrorDecayRate,
      cacheUseRelativeThreshold: cacheUseRelativeThreshold,
      cacheResetErrorOnCompute: cacheResetErrorOnCompute,
      controlImageData: controlImageData,
      controlImageWidth: controlImageWidth,
      controlImageHeight: controlImageHeight,
      controlStrength: controlStrength,
      controlType: controlType,
    );
  }

  /// Image-to-image generation using the upstream init_image tensor path.
  /// Call from the same worker isolate that owns this context.
  List<NativeEngineV2Image> generateImageToImage({
    required Uint8List initImageData,
    required int initImageWidth,
    required int initImageHeight,
    int initImageChannels = 3,
    required String prompt,
    String negativePrompt = '',
    required int width,
    required int height,
    int seed = -1,
    int steps = 20,
    String? sampler,
    String? scheduler,
    double? cfg,
    double? distilledGuidance,
    double? eta,
    int? clipSkip,
    double strength = 0.75,
    Uint8List? controlImageData,
    int? controlImageWidth,
    int? controlImageHeight,
    double controlStrength = 0.9,
    String? controlType,
    bool vaeTiling = false,
    List<NativeEngineV2Lora> loras = const [],
  }) {
    _ensureOpen();
    return _engine._generate(
      _context,
      prompt: prompt,
      loras: loras,
      negativePrompt: negativePrompt,
      width: width,
      height: height,
      seed: seed,
      steps: steps,
      sampler: sampler,
      scheduler: scheduler,
      cfg: cfg,
      distilledGuidance: distilledGuidance,
      eta: eta,
      clipSkip: clipSkip,
      vaeTiling: vaeTiling || _forceVaeTiling,
      initImageData: initImageData,
      initImageWidth: initImageWidth,
      initImageHeight: initImageHeight,
      initImageChannels: initImageChannels,
      strength: strength,
      controlImageData: controlImageData,
      controlImageWidth: controlImageWidth,
      controlImageHeight: controlImageHeight,
      controlStrength: controlStrength,
      controlType: controlType,
    );
  }

  /// Inpainting uses a grayscale [1,W,H] mask. A white mask matches the
  /// existing app's default behavior when no custom mask has been provided.
  List<NativeEngineV2Image> generateInpainting({
    required Uint8List initImageData,
    required int initImageWidth,
    required int initImageHeight,
    required String prompt,
    String negativePrompt = '',
    required int width,
    required int height,
    int seed = -1,
    int steps = 20,
    String? sampler,
    String? scheduler,
    double? cfg,
    double? distilledGuidance,
    double? eta,
    int? clipSkip,
    double strength = 0.75,
    Uint8List? maskImageData,
    Uint8List? controlImageData,
    int? controlImageWidth,
    int? controlImageHeight,
    double controlStrength = 0.9,
    String? controlType,
    bool vaeTiling = false,
    List<NativeEngineV2Lora> loras = const [],
  }) {
    _ensureOpen();
    final mask = maskImageData ??
        (Uint8List(initImageWidth * initImageHeight)
          ..fillRange(
            0,
            initImageWidth * initImageHeight,
            255,
          ));
    return _engine._generate(
      _context,
      prompt: prompt,
      loras: loras,
      negativePrompt: negativePrompt,
      width: width,
      height: height,
      seed: seed,
      steps: steps,
      sampler: sampler,
      scheduler: scheduler,
      cfg: cfg,
      distilledGuidance: distilledGuidance,
      eta: eta,
      clipSkip: clipSkip,
      vaeTiling: vaeTiling || _forceVaeTiling,
      initImageData: initImageData,
      initImageWidth: initImageWidth,
      initImageHeight: initImageHeight,
      initImageChannels: 3,
      maskImageData: mask,
      maskImageWidth: initImageWidth,
      maskImageHeight: initImageHeight,
      strength: strength,
      controlImageData: controlImageData,
      controlImageWidth: controlImageWidth,
      controlImageHeight: controlImageHeight,
      controlStrength: controlStrength,
      controlType: controlType,
    );
  }

  /// Outpainting uses a pre-padded RGB input image and a one-channel mask
  /// marking the newly padded region white (255). This maps to the same native
  /// init_image + mask_image path as inpainting.
  List<NativeEngineV2Image> generateOutpainting({
    required Uint8List paddedImageData,
    required int paddedWidth,
    required int paddedHeight,
    required Uint8List maskImageData,
    required String prompt,
    String negativePrompt = '',
    required int width,
    required int height,
    int seed = -1,
    int steps = 20,
    String? sampler,
    String? scheduler,
    double? cfg,
    double? distilledGuidance,
    double? eta,
    int? clipSkip,
    double strength = 0.75,
    Uint8List? controlImageData,
    int? controlImageWidth,
    int? controlImageHeight,
    double controlStrength = 0.9,
    String? controlType,
    bool vaeTiling = false,
    List<NativeEngineV2Lora> loras = const [],
  }) {
    return generateInpainting(
      initImageData: paddedImageData,
      initImageWidth: paddedWidth,
      initImageHeight: paddedHeight,
      prompt: prompt,
      loras: loras,
      negativePrompt: negativePrompt,
      width: width,
      height: height,
      seed: seed,
      steps: steps,
      sampler: sampler,
      scheduler: scheduler,
      cfg: cfg,
      distilledGuidance: distilledGuidance,
      eta: eta,
      clipSkip: clipSkip,
      strength: strength,
      maskImageData: maskImageData,
      controlImageData: controlImageData,
      controlImageWidth: controlImageWidth,
      controlImageHeight: controlImageHeight,
      controlStrength: controlStrength,
      controlType: controlType,
      vaeTiling: vaeTiling || _forceVaeTiling,
    );
  }

  void _ensureOpen() {
    if (isClosed) throw StateError('Native V2 context is already closed.');
  }

  void close() {
    if (isClosed) return;
    try {
      _clearProgressCallback();
    } finally {
      _engine._ctxFree(_context);
      _context = nullptr;
      NativeEngineV2._progressPort = null;
    }
  }
}

class NativeEngineV2DeviceMemory {
  const NativeEngineV2DeviceMemory({
    required this.freeBytes,
    required this.totalBytes,
  });

  final int freeBytes;
  final int totalBytes;

  bool get hasReading => totalBytes > 0;
  double get freeGiB => freeBytes / (1024 * 1024 * 1024);
  double get totalGiB => totalBytes / (1024 * 1024 * 1024);
  double get freePercent => totalBytes <= 0
      ? 0
      : (freeBytes / totalBytes * 100).clamp(0, 100).toDouble();
  double get usedGiB =>
      ((totalBytes - freeBytes).clamp(0, totalBytes)) / (1024 * 1024 * 1024);
}

class NativeEngineV2Image {
  const NativeEngineV2Image({
    required this.width,
    required this.height,
    required this.channels,
    required this.bytes,
  });

  final int width;
  final int height;
  final int channels;
  final Uint8List bytes;

  /// Convert native interleaved U8 pixels to Flutter RGBA8888.
  Uint8List toRgba8888() {
    final pixelCount = width * height;
    if (channels == 4) return Uint8List.fromList(bytes);
    if (channels != 1 && channels != 3) {
      throw FormatException('Unsupported image channel count: $channels.');
    }
    final rgba = Uint8List(pixelCount * 4);
    for (var pixel = 0; pixel < pixelCount; pixel++) {
      final source = pixel * channels;
      final target = pixel * 4;
      if (channels == 1) {
        final gray = bytes[source];
        rgba[target] = gray;
        rgba[target + 1] = gray;
        rgba[target + 2] = gray;
      } else {
        rgba[target] = bytes[source];
        rgba[target + 1] = bytes[source + 1];
        rgba[target + 2] = bytes[source + 2];
      }
      rgba[target + 3] = 255;
    }
    return rgba;
  }
}

class NativeEngineV2Exception implements Exception {
  const NativeEngineV2Exception(this.operation, this.status, this.details);

  final String operation;
  final int status;
  final String details;

  @override
  String toString() =>
      'Native V2: $operation failed (status $status): $details';
}
