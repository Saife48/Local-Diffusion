import 'dart:async';
import 'dart:isolate';
import 'dart:ui' as ui;
import 'dart:typed_data';
import 'dart:ffi';
import 'dart:io' show Platform;
import 'package:ffi/ffi.dart';
import 'package:gal/gal.dart';
import 'utils.dart';
import 'generation_history_store.dart';
import 'cloud_backup_client.dart';
import 'ffi_bindings.dart';
import 'stable_diffusion_service.dart';
import 'sd_image.dart';
import 'pixel_edition_preferences.dart';
import 'pixel_native_memory_policy.dart';
import 'native_engine_v2_bindings.dart';
import 'native_engine_v2_mappings.dart';

// Global variables for the isolate
SendPort? _globalSendPort;
List<String> _collectedLogs = []; // Added to collect logs within the isolate
String? _lastGenerationTime; // Added to store the last generation time
// FFI callback pointers
late final Pointer<NativeFunction<LogCallbackNative>> _logCallbackPtr;
late final Pointer<NativeFunction<ProgressCallbackNative>> _progressCallbackPtr;

// Static FFI log callback
void _staticLogCallback(int level, Pointer<Utf8> text, Pointer<Void> data) {
  final message = text.toDartString();
  final logEntry = '[Log L$level] $message';
  _collectedLogs.add(logEntry); // Add to collected logs first

  // Check for specific error messages during loading
  if (message.contains("get sd version from file failed") ||
      message.contains("new_sd_ctx_t failed") ||
      message.contains("load tensors from model loader failed")) {
    _globalSendPort?.send({
      'type': 'error',
      'errorType': 'modelError',
      'message': 'Unsupported model format or corrupted file.',
    });
    // Optionally return here if you don't want to send the raw log for these errors
    // return;
  } else if (message.contains("load tae tensors from model loader failed")) {
    _globalSendPort?.send({
      'type': 'error',
      'errorType': 'taesdError',
      'message': 'Unsupported TAESD model format or corrupted file.',
    });
    // return;
  } else if (message
      .contains("load control net tensors from model loader failed")) {
    _globalSendPort?.send({
      'type': 'error',
      'errorType': 'controlNetError',
      'message': 'Unsupported ControlNet model format or corrupted file.',
    });
    // return;
  }

  // Handle seed extraction for logs (if needed)
  if (message.contains("generating image")) {
    final seedMatch = RegExp(r'seed (\d+)').firstMatch(message);
    if (seedMatch != null) {
      final extractedSeed = int.parse(seedMatch.group(1)!);
      _globalSendPort?.send({
        'type': 'log',
        'level': level,
        'message': message,
        'seed': extractedSeed
      });
      // Don't return, allow the general log message below if needed
    }
  }

  // Send the general log message for other cases or if not returned above
  // --- Extract generation time ---
  if (message.contains("txt2img completed in")) {
    final timeMatch =
        RegExp(r'txt2img completed in ([\d.]+)s').firstMatch(message);
    if (timeMatch != null) {
      _lastGenerationTime = "${timeMatch.group(1)!}s";
      print("Isolate: Extracted generation time: $_lastGenerationTime");
      // Don't send this specific log, just store the time.
      return; // Prevent sending this log message itself
    }
  }
  _globalSendPort?.send({
    'type': 'log',
    'level': level,
    'message': message,
  });
}

// Static FFI progress callback
void _staticProgressCallback(
    int step, int steps, double time, Pointer<Void> data) {
  final progressEntry =
      '[Progress] Step $step/$steps (${time.toStringAsFixed(1)}s)';
  _collectedLogs.add(progressEntry);

  // Send immediately for real-time updates
  _globalSendPort?.send({
    'type': 'progress',
    'step': step,
    'steps': steps,
    'time': time,
  });
}

// Main processor class
class StableDiffusionProcessor {
  final String modelPath;
  final bool useFlashAttention;
  final SDType modelType;
  final Schedule schedule;
  final String? loraPath;
  final String? taesdPath;
  final bool useTinyAutoencoder;
  final void Function()? onModelLoaded;
  final void Function(LogMessage)? onLog;
  final void Function(ProgressUpdate)? onProgress;
  final String? clipLPath;
  final String? clipGPath;
  final String? t5xxlPath;
  final String? vaePath;
  final String? embedDirPath;
  final String? stackedIdEmbedDir;
  final int clipSkip;
  final bool vaeTiling;
  final String? controlNetPath;
  final Uint8List? controlImageData;
  final int? controlImageWidth;
  final int? controlImageHeight;
  final double controlStrength;
  final bool isDiffusionModelType; // Added flag for model type
  final int cpuThreads; // Resolved before the inference isolate is started.
  final bool useNativeEngineV2;
  final String nativeEngineV2Backend;
  final int androidApiLevel;
  final String nativeEngineV2Library;
  final bool livePreviewEnabled;

  late Isolate _sdIsolate;
  late SendPort _sdSendPort;
  final Completer _uninitialized = Completer();
  final ReceivePort _receivePort = ReceivePort();
  // final StreamController<ui.Image> _imageController = StreamController<ui.Image>.broadcast(); // Replaced
  final StreamController<Map<String, dynamic>> _generationResultController =
      StreamController<
          Map<String, dynamic>>.broadcast(); // New controller for image + time
  final StreamController<List<String>> _logListController =
      StreamController<List<String>>.broadcast(); // Added for logs
  final _loadingController = StreamController<bool>.broadcast();

  Stream<bool> get loadingStream => _loadingController.stream;
  // Stream<ui.Image> get imageStream => _imageController.stream; // Replaced
  Stream<Map<String, dynamic>> get generationResultStream =>
      _generationResultController.stream; // Getter for the new stream
  Stream<List<String>> get logListStream =>
      _logListController.stream; // Added getter for logs

  // Removed backend parameter from constructor

  StableDiffusionProcessor({
    required this.modelPath,
    required this.useFlashAttention,
    required this.modelType,
    required this.schedule,
    // removed required this.backend,
    this.loraPath,
    this.taesdPath,
    this.useTinyAutoencoder = false,
    this.onModelLoaded,
    this.onLog,
    this.onProgress,
    this.clipLPath,
    this.clipGPath,
    this.t5xxlPath,
    this.vaePath,
    this.embedDirPath,
    this.stackedIdEmbedDir,
    this.clipSkip = 1,
    this.vaeTiling = false,
    this.controlNetPath,
    this.controlImageData,
    this.controlImageWidth,
    this.controlImageHeight,
    this.controlStrength = 0.9,
    required this.isDiffusionModelType, // Added parameter
    int? cpuThreads,
    this.useNativeEngineV2 = false,
    this.nativeEngineV2Backend = 'vulkan',
    this.androidApiLevel = 0,
    this.nativeEngineV2Library = 'libpixel-stable-diffusion-v2-vulkan.so',
    this.livePreviewEnabled = true,
  }) : cpuThreads = cpuThreads ??
            PixelEditionPreferences.instance.effectiveCpuThreadsForModel(modelPath) {
    _initializeIsolate();
  }

  static int mapModelTypeToIndex(SDType modelType) {
    switch (modelType) {
      case SDType.NONE:
        return 39;
      case SDType.SD_TYPE_Q8_0:
        return 8;
      case SDType.SD_TYPE_Q8_1:
        return 9;
      case SDType.SD_TYPE_Q8_K:
        return 15;
      case SDType.SD_TYPE_Q6_K:
        return 14;
      case SDType.SD_TYPE_Q5_0:
        return 6;
      case SDType.SD_TYPE_Q5_1:
        return 7;
      case SDType.SD_TYPE_Q5_K:
        return 13;
      case SDType.SD_TYPE_Q4_0:
        return 2;
      case SDType.SD_TYPE_Q4_1:
        return 3;
      case SDType.SD_TYPE_Q4_K:
        return 12;
      case SDType.SD_TYPE_Q3_K:
        return 11;
      case SDType.SD_TYPE_Q2_K:
        return 10;
      default:
        return modelType.index;
    }
  }

  Future<void> _initializeIsolate() async {
    _loadingController.add(true);
    try {
      _sdIsolate = await Isolate.spawn(
        _isolateEntryPoint,
        {
          'port': _receivePort.sendPort,
          'backend': FFIBindings.getCurrentBackend(),
          'useNativeEngineV2': useNativeEngineV2,
          'nativeEngineV2Backend': nativeEngineV2Backend,
          'androidApiLevel': androidApiLevel,
          'nativeEngineV2Library': nativeEngineV2Library,
        }, // Pass current backend from FFI bindings
      );

      _receivePort.listen((message) async {
        if (message is SendPort) {
          _sdSendPort = message;
          _sdSendPort.send({
            'command': 'initialize',
            'modelPath': modelPath,
            'loraPath': loraPath,
            'taesdPath': taesdPath,
            'useTinyAutoencoder': useTinyAutoencoder,
            'useFlashAttention': useFlashAttention,
            'modelType': modelType.index,
            'schedule': schedule.index,
            'clipLPath': clipLPath,
            'clipGPath': clipGPath,
            't5xxlPath': t5xxlPath,
            'vaePath': vaePath,
            'embedDirPath': embedDirPath,
            'stackedIdEmbedDir': stackedIdEmbedDir,
            'clipSkip': clipSkip,
            'vaeTiling': vaeTiling,
            'vulkanMemorySaver':
                PixelEditionPreferences.instance.vulkanMemorySaver,
            'controlNetPath': controlNetPath,
            'isDiffusionModelType': isDiffusionModelType, // Pass the flag
            'cpuThreads': cpuThreads,
            'livePreviewEnabled': livePreviewEnabled,
          });
        } else if (message is Map) {
          switch (message['type']) {
            case 'modelLoaded':
              _uninitialized.complete();
              if (onModelLoaded != null) onModelLoaded!();
              break;
            case 'log':
              if (message.containsKey('seed')) {
                StableDiffusionService.lastUsedSeed = message['seed'];
              }
              if (onLog != null) {
                onLog!(LogMessage(message['level'], message['message']));
              }
              break;
            case 'stage':
              if (onLog != null) {
                final stage = message['stage']?.toString() ?? 'loading';
                final detail = message['detail']?.toString() ?? '';
                final total = message['total'] as int? ?? 0;
                final completed = message['completed'] as int? ?? 0;
                final suffix = total > 0 ? ' ($completed/$total)' : '';
                onLog!(LogMessage(0, 'Native V2 $stage: $detail$suffix'));
              }
              break;
            case 'progress':
              if (onProgress != null) {
                final previewBytes = message['previewRgba'];
                onProgress!(ProgressUpdate(
                  message['step'] as int,
                  message['steps'] as int,
                  (message['time'] as num).toDouble(),
                  previewRgba: previewBytes is Uint8List ? previewBytes : null,
                  previewWidth: message['previewWidth'] as int?,
                  previewHeight: message['previewHeight'] as int?,
                  previewStatus: message['previewStatus']?.toString(),
                ));
              }
              break;
            case 'preview_error':
              final previewError =
                  message['message']?.toString() ?? 'Unknown native preview error';
              final previewSteps = message['steps'] as int? ?? 0;
              if (onProgress != null && previewSteps > 0) {
                onProgress!(ProgressUpdate(
                  message['step'] as int? ?? 0,
                  previewSteps,
                  (message['time'] as num? ?? 0).toDouble(),
                  previewStatus: 'error',
                  previewError: previewError,
                ));
              }
              if (onLog != null) {
                onLog!(LogMessage(0, 'Live preview error: $previewError'));
              }
              break;
            case 'image':
              final completer = Completer<ui.Image>();
              ui.decodeImageFromPixels(
                message['bytes'],
                message['width'],
                message['height'],
                ui.PixelFormat.rgba8888,
                completer.complete,
              );
              final image = await completer.future;
              final generationTime = message['generationTime']; // Extract time
              // Add both image and time to the new stream
              _generationResultController.add({
                'image': image,
                'generationTime': generationTime,
              });
              break;
            case 'logs': // Handle the collected logs
              _logListController.add(List<String>.from(message['logs']));
              break;
            case 'error': // Handle errors sent from the isolate
              print(
                  "Error from isolate (${message['errorType']}): ${message['message']}");
              // Propagate the specific error type and message to the main UI
              if (onLog != null) {
                // Use onLog or a dedicated onError callback if preferred
                onLog!(LogMessage(
                    -1, // Indicate error level
                    "Error (${message['errorType']}): ${message['message']}"));
              }
              // Send the error details to the main UI state handler
              _handleLoadingError(message['errorType'], message['message']);
              break;
          }
        }
      });
    } finally {
      _loadingController.add(false);
    }
  }

  // Isolate entry point - runs in the separate isolate
  static void _isolateEntryPoint(Map<String, dynamic> args) {
    final SendPort mainSendPort = args['port'];
    bool useV2 = args['useNativeEngineV2'] == true;
    final bool v2Requested = useV2;
    final String backendName = args['backend']?.toString() ?? 'CPU';
    String activeLegacyBackend = backendName;
    _globalSendPort = mainSendPort;

    NativeEngineV2? v2Engine;
    NativeEngineV2Context? v2Context;
    String? v2Scheduler;

    if (useV2) {
      try {
        final libraryName =
            args['nativeEngineV2Library']?.toString() ??
                'libpixel-stable-diffusion-v2-vulkan.so';
        final apiLevel = args['androidApiLevel'] as int? ?? 0;
        v2Engine = NativeEngineV2.open(
          libraryName,
          androidApiLevel: apiLevel,
        );
        print('Isolate: Native Engine V2 library opened: $libraryName');
      } catch (e) {
        mainSendPort.send({
          'type': 'log',
          'level': 1,
          'message':
              'Native V2 could not be opened; falling back to Legacy CPU: $e',
        });
        useV2 = false;
        activeLegacyBackend = 'CPU';
      }
    }

    if (!useV2) {
      try {
        final legacyBackend = v2Requested ? 'CPU' : backendName;
        FFIBindings.initializeBindings(legacyBackend);
        print('Isolate: Legacy $legacyBackend bindings initialized.');
      } catch (e) {
        mainSendPort.send({
          'type': 'error',
          'errorType': 'ffiInitError',
          'message': 'Could not open Native V2 or Legacy CPU: $e',
        });
        return;
      }

      _logCallbackPtr =
          Pointer.fromFunction<LogCallbackNative>(_staticLogCallback);
      _progressCallbackPtr =
          Pointer.fromFunction<ProgressCallbackNative>(_staticProgressCallback);
    }

    final ReceivePort isolateReceivePort = ReceivePort();
    mainSendPort.send(isolateReceivePort.sendPort);

    Pointer<Void>? ctx;
    print('Isolate started (V2: $useV2)');

    isolateReceivePort.listen((message) {
      print("Received message in isolate: ${message['command']}");
      if (message is Map) {
        switch (message['command']) {
          case 'initialize':
            if (useV2) {
              var v2Threads = 1;
              try {
                final requestedBackend =
                    (args['nativeEngineV2Backend']?.toString() ?? 'vulkan')
                        .toLowerCase();
                final configuredThreads = message['cpuThreads'] as int? ?? 0;
                v2Threads = (configuredThreads > 0
                        ? configuredThreads
                        : Platform.numberOfProcessors)
                    .clamp(1, 64)
                    .toInt();
                v2Scheduler = NativeEngineV2Mappings.scheduler(
                  message['schedule'] as int? ?? 0,
                );

                String? nonEmptyPath(String key) {
                  final value = message[key]?.toString().trim() ?? '';
                  return value.isEmpty ? null : value;
                }

                final legacyOnlyComponents = <String>[
                  if (nonEmptyPath('loraPath') != null) 'LoRA directory',
                  if (nonEmptyPath('embedDirPath') != null) 'textual-inversion embeddings',
                  if (nonEmptyPath('stackedIdEmbedDir') != null) 'stacked identity embeddings',
                  if (nonEmptyPath('controlNetPath') != null) 'ControlNet conditioning',
                ];
                if (legacyOnlyComponents.isNotEmpty) {
                  throw UnsupportedError(
                    'This model uses components not yet integrated in Native V2: '
                    '${legacyOnlyComponents.join(', ')}. Falling back to Legacy CPU.',
                  );
                }

                NativeEngineV2Context loadV2Context(String backend) {
                  return v2Engine!.loadModel(
                    modelPath: message['modelPath'].toString(),
                    threads: v2Threads,
                    backend: backend,
                    isDiffusionModelType:
                        message['isDiffusionModelType'] == true,
                    clipLPath: message['clipLPath']?.toString(),
                    clipGPath: message['clipGPath']?.toString(),
                    t5xxlPath: message['t5xxlPath']?.toString(),
                    vaePath: message['vaePath']?.toString(),
                    taesdPath: message['useTinyAutoencoder'] == true
                        ? message['taesdPath']?.toString()
                        : null,
                    controlNetPath: message['controlNetPath']?.toString(),
                    weightType: NativeEngineV2Mappings.weightType(
                      message['modelType'] as int? ?? 0,
                    ),
                    flashAttention: message['useFlashAttention'] == true,
                    diffusionFlashAttention:
                        message['useFlashAttention'] == true,
                    lowMemoryVulkanProfile:
                        message['vulkanMemorySaver'] == true,
                    progressPort: mainSendPort,
                    preloadModels: true,
                    livePreviewEnabled: message['livePreviewEnabled'] != false,
                    livePreviewInterval: 4,
                  );
                }

                try {
                  v2Context = loadV2Context(requestedBackend);
                } catch (backendError) {
                  if (requestedBackend != 'vulkan') rethrow;
                  mainSendPort.send({
                    'type': 'log',
                    'level': 1,
                    'message':
                        'V2 Vulkan model initialization failed; retrying V2 CPU: $backendError',
                  });
                  v2Context = loadV2Context('cpu');
                }

              } catch (e) {
                mainSendPort.send({
                  'type': 'log',
                  'level': 1,
                  'message':
                      'Native V2 model loading failed; falling back to Legacy CPU: $e',
                });
                try {
                  v2Context?.close();
                } catch (_) {
                  // Continue with the isolated legacy fallback.
                }
                v2Context = null;
                v2Engine = null;
                useV2 = false;
                activeLegacyBackend = 'CPU';
                try {
                  FFIBindings.initializeBindings('CPU');
                  _logCallbackPtr =
                      Pointer.fromFunction<LogCallbackNative>(_staticLogCallback);
                  _progressCallbackPtr =
                      Pointer.fromFunction<ProgressCallbackNative>(_staticProgressCallback);
                } catch (fallbackError) {
                  mainSendPort.send({
                    'type': 'error',
                    'errorType': 'modelError',
                    'message':
                        'Native V2 and Legacy CPU initialization both failed: $fallbackError',
                  });
                  break;
                }
              }

              if (useV2) {
                mainSendPort.send({
                  'type': 'log',
                  'level': 0,
                  'message':
                      'Native Engine V2 ready on ${v2Context!.backend} '
                      '(${v2Threads} threads).',
                });
                mainSendPort.send({'type': 'modelLoaded'});
                break;
              }
            }

            print("Initializing SD model in isolate...");
            FFIBindings.setLogCallback(_logCallbackPtr, nullptr);
            FFIBindings.setProgressCallback(_progressCallbackPtr, nullptr);

            Pointer<Utf8>? modelPathUtf8;
            Pointer<Utf8>?
                diffusionModelPathUtf8; // Added for the diffusion model path
            Pointer<Utf8>? clipLPathUtf8;
            Pointer<Utf8>? clipGPathUtf8;
            Pointer<Utf8>? t5xxlPathUtf8;
            Pointer<Utf8>? vaePathUtf8;
            Pointer<Utf8>? loraDirUtf8;
            Pointer<Utf8>? taesdPathUtf8;
            Pointer<Utf8>? stackedIdEmbedDirUtf8;
            Pointer<Utf8>? embedDirUtf8;
            Pointer<Utf8>? controlNetPathUtf8;
            Pointer<Utf8>? emptyUtf8;

            try {
              emptyUtf8 = "".toNativeUtf8(); // Reusable empty string
              final bool isDiffusionModelType = message['isDiffusionModelType'];
              final String modelPathString = message['modelPath'].toString();

              // Assign path to the correct pointer based on the flag
              if (isDiffusionModelType) {
                modelPathUtf8 = emptyUtf8; // Pass empty for standard model path
                diffusionModelPathUtf8 = modelPathString.toNativeUtf8();
                print(
                    "Isolate: Using diffusion_model_path for $modelPathString");
              } else {
                modelPathUtf8 = modelPathString.toNativeUtf8();
                diffusionModelPathUtf8 =
                    emptyUtf8; // Pass empty for diffusion model path
                print("Isolate: Using model_path for $modelPathString");
              }

              // Prepare other paths (use emptyUtf8 if null/empty)
              clipLPathUtf8 =
                  message['clipLPath']?.toString().toNativeUtf8() ?? emptyUtf8;
              clipGPathUtf8 =
                  message['clipGPath']?.toString().toNativeUtf8() ?? emptyUtf8;
              t5xxlPathUtf8 =
                  message['t5xxlPath']?.toString().toNativeUtf8() ?? emptyUtf8;
              vaePathUtf8 =
                  message['vaePath']?.toString().toNativeUtf8() ?? emptyUtf8;
              loraDirUtf8 = message['loraPath']?.toString().toNativeUtf8() ??
                  "/".toNativeUtf8(); // Default if null
              taesdPathUtf8 = (message['useTinyAutoencoder'] &&
                      message['taesdPath'] != null)
                  ? message['taesdPath'].toString().toNativeUtf8()
                  : emptyUtf8;
              stackedIdEmbedDirUtf8 =
                  message['stackedIdEmbedDir']?.toString().toNativeUtf8() ??
                      emptyUtf8;
              embedDirUtf8 =
                  message['embedDirPath']?.toString().toNativeUtf8() ??
                      emptyUtf8;
              controlNetPathUtf8 =
                  message['controlNetPath']?.toString().toNativeUtf8() ??
                      emptyUtf8;

              final configuredThreads = (message['cpuThreads'] as int?) ?? 0;
              final nThreads = configuredThreads > 0
                  ? configuredThreads
                  : FFIBindings.getCores();
              final memoryPolicy = PixelNativeMemoryPolicy.resolve(
                backend: FFIBindings.getCurrentBackend(),
                vulkanMemorySaver: message['vulkanMemorySaver'] == true,
                manualVaeTiling: message['vaeTiling'] == true,
                hasControlNet: message['controlNetPath'] != null &&
                    message['controlNetPath'].toString().trim().isNotEmpty,
              );
              print(
                'Native memory policy: backend=${FFIBindings.getCurrentBackend()}, '
                'VAE tiling=${memoryPolicy.vaeTiling}, '
                'CLIP on CPU=${memoryPolicy.keepClipOnCpu}, '
                'ControlNet on CPU=${memoryPolicy.keepControlNetOnCpu}, '
                'VAE on CPU=${memoryPolicy.keepVaeOnCpu}',
              );

              ctx = FFIBindings.newSdCtx(
                modelPathUtf8, // 1
                clipLPathUtf8, // 2
                clipGPathUtf8, // 3
                t5xxlPathUtf8, // 4
                diffusionModelPathUtf8, // 5
                vaePathUtf8, // 6
                taesdPathUtf8, // 7
                controlNetPathUtf8, // 8
                loraDirUtf8, // 9
                embedDirUtf8, // 10
                stackedIdEmbedDirUtf8, // 11
                true, // 12 vae_decode_only: Text-to-Image never needs the VAE encoder
                memoryPolicy.vaeTiling, // 13 VAE tiling (auto for safe Vulkan)
                false, // 14 free_params_immediately
                nThreads, // 15 n_threads
                mapModelTypeToIndex(
                    SDType.values[message['modelType']]), // 16 wtype
                0, // 17 rng_type (STD_DEFAULT_RNG)
                message['schedule'], // 18 schedule
                memoryPolicy.keepClipOnCpu, // 19 keep_clip_on_cpu
                memoryPolicy.keepControlNetOnCpu, // 20 keep_control_net_cpu
                memoryPolicy.keepVaeOnCpu, // 21 keep_vae_on_cpu
                message['useFlashAttention'], // 22 diffusion_flash_attn
              );

              if (ctx != null && ctx!.address != 0) {
                print("Model initialized successfully in isolate");
                mainSendPort.send({'type': 'modelLoaded'});
              } else {
                // Check if an error was already sent by the log callback
                // If not, send a generic model loading error.
                // This handles cases where newSdCtx returns null without a specific log.
                print(
                    "Failed to initialize model in isolate (ctx is null or address is 0)");
                // Avoid sending duplicate errors if one was already sent via log callback
                // A more robust way might involve tracking if an error was sent.
                // For simplicity, we'll rely on the log callback for specific errors.
                // If no specific error log was caught, send a generic one.
                // Check _collectedLogs for recent errors before sending generic one?
                bool specificErrorSent = _collectedLogs.any((log) =>
                    log.contains("failed") || // Basic check
                    log.contains("error")); // Basic check

                if (!specificErrorSent) {
                  mainSendPort.send({
                    'type': 'error',
                    'errorType': 'modelError', // Generic model error
                    'message':
                        'Failed to initialize model context. Check model compatibility or file integrity.'
                  });
                }
              }
            } catch (e) {
              print("Error initializing model in isolate: $e");
              mainSendPort.send({
                'type': 'error',
                'message': "Initialization error: ${e.toString()}"
              });
            } finally {
              // Free allocated memory
              // Only free if it's not pointing to the shared emptyUtf8
              if (modelPathUtf8 != null &&
                  modelPathUtf8.address != emptyUtf8?.address)
                calloc.free(modelPathUtf8);
              if (diffusionModelPathUtf8 != null &&
                  diffusionModelPathUtf8.address != emptyUtf8?.address)
                calloc.free(diffusionModelPathUtf8);
              if (clipLPathUtf8 != null &&
                  clipLPathUtf8.address != emptyUtf8?.address)
                calloc.free(clipLPathUtf8);
              if (clipGPathUtf8 != null &&
                  clipGPathUtf8.address != emptyUtf8?.address)
                calloc.free(clipGPathUtf8);
              if (t5xxlPathUtf8 != null &&
                  t5xxlPathUtf8.address != emptyUtf8?.address)
                calloc.free(t5xxlPathUtf8);
              if (vaePathUtf8 != null &&
                  vaePathUtf8.address != emptyUtf8?.address)
                calloc.free(vaePathUtf8);
              // Special case for loraDirUtf8 which defaults to "/"
              if (loraDirUtf8 != null &&
                  loraDirUtf8.address != "/".toNativeUtf8().address)
                calloc.free(loraDirUtf8);
              if (taesdPathUtf8 != null &&
                  taesdPathUtf8.address != emptyUtf8?.address)
                calloc.free(taesdPathUtf8);
              if (stackedIdEmbedDirUtf8 != null &&
                  stackedIdEmbedDirUtf8.address != emptyUtf8?.address)
                calloc.free(stackedIdEmbedDirUtf8);
              if (embedDirUtf8 != null &&
                  embedDirUtf8.address != emptyUtf8?.address)
                calloc.free(embedDirUtf8);
              if (controlNetPathUtf8 != null &&
                  controlNetPathUtf8.address != emptyUtf8?.address)
                calloc.free(controlNetPathUtf8);
              // Free the reusable empty string pointer *once* at the end
              if (emptyUtf8 != null) calloc.free(emptyUtf8);
            }
            break;

          case 'generate':
            _lastGenerationTime = null;
            _collectedLogs.clear();
            final routeMessage = useV2
                ? 'Inference route: Native V2 is active; Tensor G2 NNAPI SiLU diagnostics enabled.'
                : 'Inference route: Legacy $activeLegacyBackend is active; Tensor G2 NNAPI SiLU offload is NOT RUN.';
            _collectedLogs.add(routeMessage);
            mainSendPort.send({
              'type': 'log',
              'level': 0,
              'message': routeMessage,
            });

            if (useV2) {
              if (v2Context == null || v2Context!.isClosed) {
                mainSendPort.send({
                  'type': 'error',
                  'errorType': 'generationError',
                  'message': 'Native Engine V2 model is not initialized.',
                });
                break;
              }

              try {
                // Reset before request validation so every attempted V2 generation
                // gets a fresh report, including requests rejected by V2.
                v2Engine!.resetNnapiSiluStats();
                final prompt = message['prompt']?.toString() ?? '';
                final unsupported = <String>[];
                if ((message['inputIdImagesPath']?.toString() ?? '').trim().isNotEmpty) {
                  unsupported.add('PhotoMaker/reference-image conditioning');
                }
                if ((message['batchCount'] as int? ?? 1) > 1) {
                  unsupported.add('multi-image batches');
                }
                if (message['controlImageData'] != null) {
                  unsupported.add('ControlNet input (control-type selection is not yet wired)');
                }
                if ((message['slgScale'] as num? ?? 0).toDouble() != 0) {
                  unsupported.add('SLG');
                }
                if ((message['skipLayersText']?.toString() ?? '').trim().isNotEmpty) {
                  unsupported.add('custom skip-layers');
                }
                if ((message['styleStrength'] as num? ?? 1).toDouble() != 1) {
                  unsupported.add('custom style strength');
                }
                if (message['normalizeInput'] == true) {
                  unsupported.add('input normalization');
                }
                if (RegExp(r'<lora:', caseSensitive: false).hasMatch(prompt)) {
                  unsupported.add('LoRA prompt tags');
                }
                if (unsupported.isNotEmpty) {
                  throw UnsupportedError(
                    'This request uses features not yet integrated in Native V2: '
                    '${unsupported.join(', ')}. Select a Legacy backend for this request.',
                  );
                }

                final stopwatch = Stopwatch()..start();
                final images = v2Context!.generateTextToImage(
                  prompt: prompt,
                  negativePrompt:
                      message['negativePrompt']?.toString() ?? '',
                  width: message['width'] as int,
                  height: message['height'] as int,
                  seed: message['seed'] as int? ?? -1,
                  steps: message['sampleSteps'] as int? ?? 20,
                  batchCount: 1,
                  sampler: NativeEngineV2Mappings.sampler(
                    message['sampleMethod'] as int? ?? 0,
                  ),
                  scheduler: v2Scheduler,
                  cfg: (message['cfgScale'] as num?)?.toDouble() ?? 7.0,
                  distilledGuidance:
                      (message['guidance'] as num?)?.toDouble(),
                  eta: (message['eta'] as num?)?.toDouble(),
                  clipSkip: message['clipSkip'] as int? ?? 0,
                  vaeTiling: message['vaeTiling'] == true,
                );
                stopwatch.stop();
                final nnapiStats = v2Engine!.nnapiSiluStatsJson;
                _collectedLogs.add('Tensor G2 NNAPI SiLU statistics: $nnapiStats');
                mainSendPort.send({
                  'type': 'log',
                  'level': 0,
                  'message': 'Tensor G2 NNAPI SiLU statistics: $nnapiStats',
                });

                if (images.isEmpty) {
                  throw StateError('Native Engine V2 returned no image.');
                }
                final generated = images.first;
                final rgba = generated.toRgba8888();
                final expectedBytes = generated.width * generated.height * 4;
                if (rgba.length != expectedBytes) {
                  throw StateError(
                    'Native Engine V2 returned an invalid RGBA image buffer.',
                  );
                }
                final generationTime =
                    '${(stopwatch.elapsedMilliseconds / 1000).toStringAsFixed(2)}s';
                _lastGenerationTime = generationTime;
                final usedSeed = message['seed'] as int? ?? -1;
                if (usedSeed >= 0) {
                  mainSendPort.send({
                    'type': 'log',
                    'level': 0,
                    'message': 'Native V2 generation seed: $usedSeed',
                    'seed': usedSeed,
                  });
                }
                mainSendPort.send({
                  'type': 'image',
                  'bytes': rgba,
                  'width': generated.width,
                  'height': generated.height,
                  'generationTime': generationTime,
                });
                mainSendPort.send({
                  'type': 'logs',
                  'logs': List<String>.from(_collectedLogs),
                });
              } catch (e) {
                final nnapiStats = v2Engine?.nnapiSiluStatsJson ?? '{"backend":"unavailable"}';
                final statsLine = 'Tensor G2 NNAPI SiLU statistics (generation failed): $nnapiStats';
                _collectedLogs.add(statsLine);
                mainSendPort.send({
                  'type': 'log',
                  'level': 1,
                  'message': statsLine,
                });
                mainSendPort.send({
                  'type': 'error',
                  'errorType': 'generationError',
                  'message': 'Native Engine V2 generation failed: $e',
                });
                mainSendPort.send({
                  'type': 'logs',
                  'logs': List<String>.from(_collectedLogs),
                });
              }
              break;
            }

            if (ctx == null || ctx!.address == 0) {
              print("Context is null in isolate, cannot generate image");
              mainSendPort.send({
                'type': 'error',
                'message': 'Model not initialized in isolate'
              });
              break; // Exit case
            }

            print(
                "Starting image generation in isolate with context: ${ctx!.address}");
            Pointer<Utf8>? promptUtf8;
            Pointer<Utf8>? negPromptUtf8;
            Pointer<Utf8>? inputIdImagesPathUtf8;
            Pointer<SDImage>? controlCondPtr;
            Pointer<Uint8>? controlDataPtr;
            Pointer<Int32>? skipLayersPtr; // Pointer for skip_layers array
            int skipLayersCount = 0; // Count for skip_layers

            try {
              promptUtf8 = message['prompt'].toString().toNativeUtf8();
              negPromptUtf8 =
                  message['negativePrompt'].toString().toNativeUtf8();
              inputIdImagesPathUtf8 =
                  message['inputIdImagesPath']?.toString().toNativeUtf8() ??
                      "".toNativeUtf8();
              final styleStrength = message['styleStrength'] ?? 1.0;

              // --- Prepare skip_layers ---
              final String? skipLayersText = message['skipLayersText'];
              if (skipLayersText != null && skipLayersText.isNotEmpty) {
                // Existing logic to parse skipLayersText
                try {
                  final numbersString =
                      skipLayersText.substring(1, skipLayersText.length - 1);
                  final layerIndices = numbersString
                      .split(',')
                      .map((s) => int.parse(s.trim()))
                      .toList();

                  if (layerIndices.isNotEmpty) {
                    skipLayersCount = layerIndices.length;
                    skipLayersPtr = malloc<Int32>(skipLayersCount);
                    for (int i = 0; i < skipLayersCount; i++) {
                      skipLayersPtr[i] = layerIndices[i];
                    }
                    print(
                        "Isolate: Parsed skip_layers: ${layerIndices.join(', ')} (Count: $skipLayersCount)");
                  } else {
                    // Parsing resulted in empty list, use default
                    print(
                        "Isolate: Parsed skip_layers resulted in empty list, using default [7, 8, 9]");
                    skipLayersCount = 3;
                    skipLayersPtr = malloc<Int32>(skipLayersCount);
                    skipLayersPtr[0] = 7;
                    skipLayersPtr[1] = 8;
                    skipLayersPtr[2] = 9;
                  }
                } catch (e) {
                  print(
                      "Isolate: Error parsing skip_layers '$skipLayersText': $e. Using default [7, 8, 9]");
                  // Error parsing, use default
                  skipLayersCount = 3;
                  skipLayersPtr = malloc<Int32>(skipLayersCount);
                  skipLayersPtr[0] = 7;
                  skipLayersPtr[1] = 8;
                  skipLayersPtr[2] = 9;
                }
              } else {
                // skipLayersText is null or empty, use default
                print(
                    "Isolate: skipLayersText is null or empty, using default [7, 8, 9]");
                skipLayersCount = 3;
                skipLayersPtr = malloc<Int32>(skipLayersCount);
                skipLayersPtr[0] = 7;
                skipLayersPtr[1] = 8;
                skipLayersPtr[2] = 9;
              }
              // --- End Prepare skip_layers ---

              // Prepare control image data if provided
              if (message['controlImageData'] != null) {
                final controlImageData =
                    message['controlImageData'] as Uint8List;
                final controlWidth = message['controlImageWidth'] as int;
                final controlHeight = message['controlImageHeight'] as int;

                controlDataPtr = malloc<Uint8>(controlImageData.length);
                controlDataPtr!
                    .asTypedList(controlImageData.length)
                    .setAll(0, controlImageData);

                controlCondPtr = malloc<SDImage>();
                controlCondPtr.ref
                  ..width = controlWidth
                  ..height = controlHeight
                  ..channel = 3 // Assuming RGB
                  ..data = controlDataPtr;
              }

              final result = FFIBindings.txt2img(
                ctx!,
                promptUtf8,
                negPromptUtf8,
                message['clipSkip'], // Already passed
                message['cfgScale'], // Already passed
                message['guidance'], // New
                message['eta'], // New
                message['width'], // Already passed
                message['height'], // Already passed
                message['sampleMethod'], // Already passed
                message['sampleSteps'], // Already passed
                message['seed'], // Already passed
                message['batchCount'], // Already passed
                controlCondPtr ?? nullptr, // Already passed
                message['controlStrength'], // Already passed
                styleStrength, // Already passed
                message['normalizeInput'], // Use the passed value
                inputIdImagesPathUtf8, // Already passed
                skipLayersPtr ?? nullptr, // New - Pass pointer or null
                skipLayersCount, // New - Pass count
                message['slgScale'], // New
                message['skipLayerStart'], // New
                message['skipLayerEnd'], // New
              );

              print("Generation result address in isolate: ${result.address}");

              if (result.address != 0) {
                final image = result.cast<SDImage>().ref;
                // Ensure channel is 3 (RGB) before processing
                if (image.channel == 3) {
                  final bytes = image.data
                      .asTypedList(message['width'] * message['height'] * 3);
                  final rgbaBytes =
                      Uint8List(message['width'] * message['height'] * 4);

                  for (var i = 0;
                      i < message['width'] * message['height'];
                      i++) {
                    rgbaBytes[i * 4] = bytes[i * 3]; // R
                    rgbaBytes[i * 4 + 1] = bytes[i * 3 + 1]; // G
                    rgbaBytes[i * 4 + 2] = bytes[i * 3 + 2]; // B
                    rgbaBytes[i * 4 + 3] = 255; // A
                  }

                  mainSendPort.send({
                    'type': 'image',
                    'bytes': rgbaBytes,
                    'width': message['width'],
                    'height': message['height'],
                    'generationTime': _lastGenerationTime, // Include the time
                  });
                } else {
                  print(
                      "Error: Generated image has unexpected channel count: ${image.channel}");
                  mainSendPort.send({
                    'type': 'error',
                    'message':
                        'Generated image has unexpected channel count: ${image.channel}'
                  });
                }
                // Free the native image data *after* processing
                calloc.free(image.data);
                calloc.free(
                    result.cast<Void>()); // Free the result pointer itself
              } else {
                print(
                    "Image generation failed in isolate (result address is 0)");
                mainSendPort.send({
                  'type': 'error',
                  'errorType': 'generationError', // Specific error type
                  'message': 'Image generation failed in isolate'
                });
              }

              // Send collected logs regardless of success or failure
              mainSendPort.send({
                'type': 'logs',
                'logs': _collectedLogs,
              });
            } catch (e) {
              print("Error generating image in isolate: $e");
              mainSendPort.send({
                'type': 'error',
                'errorType': 'generationError', // Specific error type
                'message': "Generation error: ${e.toString()}"
              });
              // Send logs even if there was an error during generation
              mainSendPort.send({
                'type': 'logs',
                'logs': _collectedLogs,
              });
            } finally {
              // Free allocated memory for this generation
              if (promptUtf8 != null) calloc.free(promptUtf8);
              if (negPromptUtf8 != null) calloc.free(negPromptUtf8);
              if (inputIdImagesPathUtf8 != null &&
                  inputIdImagesPathUtf8.address != "".toNativeUtf8().address) {
                calloc.free(inputIdImagesPathUtf8); // Check against empty
              }
              if (controlCondPtr != null) {
                // Don't free controlCondPtr.ref.data here if it points to controlDataPtr
                malloc.free(controlCondPtr); // Free the SDImage struct itself
              }
              if (controlDataPtr != null) {
                malloc.free(controlDataPtr); // Free the image data buffer
              }
              if (skipLayersPtr != null && skipLayersPtr != nullptr) {
                malloc.free(skipLayersPtr); // Free the skip_layers array
              }
            }
            break;

          case 'dispose':
            if (useV2) {
              try {
                v2Context?.close();
              } catch (e) {
                print('Error closing Native Engine V2 context: $e');
              }
              v2Context = null;
              print('Native Engine V2 context closed.');
            } else if (ctx != null && ctx?.address != 0) {
              FFIBindings.freeSdCtx(ctx!);
              ctx = null;
              print("Model context freed in isolate.");
            } else {
              print("No model context to free in isolate.");
            }
            mainSendPort.send({'type': 'disposed'});
            // Close the isolate's receive port to allow the isolate to terminate
            isolateReceivePort.close();
            break;
        }
      }
    });
  } // End of _isolateEntryPoint

  // --- Methods called from the main isolate ---

  Future<void> generateImage({
    required String prompt,
    String negativePrompt = "",
    int clipSkip = 0, // Default changed to 0 as per UI
    double cfgScale = 7.0,
    double guidance = 3.5, // Default changed as per UI
    double eta = 0.0, // New parameter with default
    int width = 512,
    int height = 512,
    int sampleMethod = 0,
    int sampleSteps = 20,
    int seed = -1, // Default changed as per UI
    int batchCount = 1,
    String? inputIdImagesPath,
    double styleStrength = 1.0,
    Uint8List? controlImageData,
    int? controlImageWidth,
    int? controlImageHeight,
    double controlStrength = 0.9,
    double slgScale = 0.0, // New parameter with default
    String? skipLayersText, // New parameter (nullable string)
    double skipLayerStart = 0.01, // New parameter with default
    double skipLayerEnd = 0.2, // New parameter with default
    bool normalizeInput = false, // Added normalizeInput parameter
  }) async {
    _loadingController.add(true); // Indicate loading starts
    try {
      await _uninitialized.future; // Ensure isolate is initialized
      // Add a small delay if needed, though Completer should handle readiness
      // await Future.delayed(const Duration(milliseconds: 100));
      _sdSendPort.send({
        'command': 'generate',
        'prompt': prompt,
        'negativePrompt': negativePrompt,
        'clipSkip': clipSkip, // Already passed
        'cfgScale': cfgScale, // Already passed
        'guidance': guidance, // New
        'eta': eta, // New
        'width': width, // Already passed
        'height': height, // Already passed
        'sampleMethod': sampleMethod, // Already passed
        'sampleSteps': sampleSteps, // Already passed
        'seed': seed, // Already passed
        'batchCount': batchCount, // Already passed
        'inputIdImagesPath': inputIdImagesPath, // Already passed
        'styleStrength': styleStrength, // Already passed
        'controlImageData': controlImageData, // Already passed
        'controlImageWidth': controlImageWidth, // Already passed
        'controlImageHeight': controlImageHeight, // Already passed
        'controlStrength': controlStrength, // Already passed
        'slgScale': slgScale, // New
        'skipLayersText': skipLayersText, // New (pass the string)
        'skipLayerStart': skipLayerStart, // New
        'skipLayerEnd': skipLayerEnd, // New
        'normalizeInput': normalizeInput, // Pass the new value
      });
    } catch (e) {
      print("Error sending generate command: $e");
      _loadingController.add(false); // Ensure loading stops on error
    } finally {
      // Loading state might be managed differently now, perhaps based on receiving image/logs/error
      // Consider removing this immediate false setting if loading should persist until completion/error
      // _loadingController.add(false);
    }
  }

  Future<String> saveGeneratedImage(ui.Image image, String prompt, int width,
      int height, SampleMethod sampleMethod, {
      String generationMode = 'Text to Image',
      String negativePrompt = '',
      double? cfgScale,
      double? guidance,
      int? steps,
      int? clipSkip,
  }) async {
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    if (bytes == null) return 'Failed to encode image';

    try {
      await GenerationHistoryStore.instance.add(
        imageBytes: bytes.buffer.asUint8List(),
        prompt: prompt,
        negativePrompt: negativePrompt,
        modelName: modelPath.split('/').last,
        steps: steps,
        cfgScale: cfgScale,
        guidance: guidance,
        clipSkip: clipSkip,
        width: width,
        height: height,
        sampler: sampleMethod.displayName,
        seed: StableDiffusionService.lastUsedSeed?.toString() ?? 'Unknown',
        mode: generationMode,
      );
    } catch (error) {
      // History is optional: never prevent the original gallery save.
      print('Could not save generation history: $error');
    }

    // If the user opted in, queue an encrypted MEGA upload independently of
    // the local-history switch. Cloud failures never block the gallery save.
    unawaited(CloudBackupClient.enqueueGeneratedImage(
      imageBytes: bytes.buffer.asUint8List(),
      width: width,
      height: height,
      mode: generationMode,
    ));

    print("Saving image with seed: ${StableDiffusionService.lastUsedSeed}");

    final seedString = StableDiffusionService.lastUsedSeed != null
        ? '_seed${StableDiffusionService.lastUsedSeed}'
        : '';

    final fileName =
        '${sanitizePrompt(prompt)}_${width}x${height}_${sampleMethod.displayName}${seedString}_${generateRandomSequence(5)}';

    try {
      await Gal.putImageBytes(
        bytes.buffer.asUint8List(),
        name: fileName,
        album: 'Local Diffusion V2 Experimental',
      );
      print('Image saved successfully as $fileName');
      return 'Image saved as $fileName';
    } catch (e) {
      print('Failed to save image: $e');
      return 'Failed to save image: $e';
    }
  }

  void dispose() {
    print("Disposing StableDiffusionProcessor...");
    _loadingController.close();
    // Check if _sdSendPort has been initialized before sending
    if (_uninitialized.isCompleted) {
      try {
        _sdSendPort.send({'command': 'dispose'});
      } catch (e) {
        print(
            "Error sending dispose command (isolate might already be gone): $e");
      }
    }

    // Give the isolate a moment to process the dispose command before killing
    Future.delayed(Duration(milliseconds: 200), () {
      print("Killing isolate...");
      _sdIsolate.kill(priority: Isolate.immediate);
    });

    _receivePort.close();
    // _imageController.close(); // Replaced
    _generationResultController.close(); // Close the new result controller
    _logListController.close(); // Close the new controller
    print("StableDiffusionProcessor disposed.");
  }

  // Helper in main class to pass error details to the UI state handler
  void _handleLoadingError(String errorType, String errorMessage) {
    // This method needs access to the main UI's state update mechanism.
    // Since this class doesn't directly hold the state, we'll rely on the
    // message listening mechanism in main.dart to update the state.
    // We just ensure the error message is sent correctly from the isolate.
    // The actual state update happens in main.dart's _receivePort.listen.
    print("Passing error to main thread: $errorType - $errorMessage");
  }
}
