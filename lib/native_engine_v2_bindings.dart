import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// Isolated bindings for the pinned opaque-options stable-diffusion.cpp API.
/// Never pass this library to the legacy FFIBindings class.
class NativeEngineV2 {
  NativeEngineV2._(this._lib) {
    _ctxOptions = _lib.lookupFunction<Pointer<Void> Function(),
        Pointer<Void> Function()>('sd_ctx_opt_create');
    _imageOptions = _lib.lookupFunction<Pointer<Void> Function(),
        Pointer<Void> Function()>('sd_img_gen_opt_create');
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
    _ctxCreate = _lib.lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Pointer<Void>>),
        int Function(Pointer<Void>, Pointer<Pointer<Void>>)>(
      'sd_ctx_create',
    );
    _ctxFree = _lib.lookupFunction<Void Function(Pointer<Void>),
        void Function(Pointer<Void>)>('sd_ctx_free');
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
  }

  factory NativeEngineV2.open(String libraryPath) =>
      NativeEngineV2._(DynamicLibrary.open(libraryPath));

  final DynamicLibrary _lib;
  late final Pointer<Void> Function() _ctxOptions;
  late final Pointer<Void> Function() _imageOptions;
  late final void Function(Pointer<Void>) _optFree;
  late final int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>)
      _setString;
  late final int Function(Pointer<Void>, Pointer<Utf8>, int) _setInt;
  late final int Function(Pointer<Void>, Pointer<Utf8>, double) _setFloat;
  late final int Function(Pointer<Void>, Pointer<Pointer<Void>>) _ctxCreate;
  late final void Function(Pointer<Void>) _ctxFree;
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

  /// Creates an opaque, lazy model context.
  /// Run this and generation from a worker isolate, not the UI isolate.
  NativeEngineV2Context loadModel({
    required String modelPath,
    int threads = 4,
  }) {
    if (modelPath.trim().isEmpty) {
      throw ArgumentError.value(modelPath, 'modelPath', 'Cannot be empty.');
    }
    if (threads < 1 || threads > 64) {
      throw RangeError.range(threads, 1, 64, 'threads');
    }

    final options = _ctxOptions();
    if (options.address == 0) {
      throw StateError('Could not allocate native model options.');
    }
    final out = calloc<Pointer<Void>>();
    out.value = nullptr;
    Pointer<Void> context = nullptr;
    try {
      _putString(options, 'model_path', modelPath);
      _putInt(options, 'n_threads', threads);
      final status = _ctxCreate(options, out);
      if (status != 0) _fail('Create model context', status);
      context = out.value;
      if (context.address == 0) {
        throw StateError('sd_ctx_create returned a null context.');
      }
      return NativeEngineV2Context._(this, context);
    } catch (_) {
      if (context.address != 0) _ctxFree(context);
      rethrow;
    } finally {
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
    String? sampler,
    double? cfg,
    double? distilledGuidance,
    double? eta,
    int? clipSkip,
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

    final options = _imageOptions();
    if (options.address == 0) {
      throw StateError('Could not allocate image-generation options.');
    }
    final out = calloc<Pointer<Void>>();
    out.value = nullptr;
    Pointer<Void> result = nullptr;
    try {
      _putString(options, 'prompt', prompt);
      if (negativePrompt.isNotEmpty) {
        _putString(options, 'negative_prompt', negativePrompt);
      }
      _putInt(options, 'width', width);
      _putInt(options, 'height', height);
      _putInt(options, 'seed', seed);
      _putInt(options, 'sample.steps', steps);
      if (sampler != null && sampler.isNotEmpty) {
        _putString(options, 'sample.method', sampler);
      }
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

/// Owns one V2 context. Close it when the loaded model is no longer needed.
class NativeEngineV2Context {
  NativeEngineV2Context._(this._engine, this._context);

  final NativeEngineV2 _engine;
  Pointer<Void> _context;

  bool get isClosed => _context.address == 0;

  List<NativeEngineV2Image> generateTextToImage({
    required String prompt,
    String negativePrompt = '',
    required int width,
    required int height,
    int seed = -1,
    int steps = 20,
    String? sampler,
    double? cfg,
    double? distilledGuidance,
    double? eta,
    int? clipSkip,
  }) {
    if (isClosed) throw StateError('Native V2 context is closed.');
    return _engine._generate(
      _context,
      prompt: prompt,
      negativePrompt: negativePrompt,
      width: width,
      height: height,
      seed: seed,
      steps: steps,
      sampler: sampler,
      cfg: cfg,
      distilledGuidance: distilledGuidance,
      eta: eta,
      clipSkip: clipSkip,
    );
  }

  void close() {
    if (isClosed) return;
    _engine._ctxFree(_context);
    _context = nullptr;
  }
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
