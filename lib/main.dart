import 'dart:io';
import 'cloud_backup_page.dart';
import 'dart:typed_data';
import 'package:dotted_border/dotted_border.dart';
import 'package:flutter/material.dart';
import 'prompt_tools.dart';
import 'package:image_picker/image_picker.dart';
import 'dart:ui' as ui;
import 'dart:async';
import 'dart:developer' as developer;
import 'package:permission_handler/permission_handler.dart'; // Added
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'ffi_bindings.dart';
import 'inpainting_page.dart';
import 'stable_diffusion_processor.dart';
import 'upscaler_page.dart';
import 'img2img_page.dart';
import 'photomaker_page.dart';
import 'package:image/image.dart' as img;
import 'canny_processor.dart';
import 'scribble2img_page.dart';
import 'outpainting_page.dart';
import 'image_processing_utils.dart'; // Import the new utility
import 'pixel_performance_monitor.dart';
import 'setting_help.dart';
import 'generation_keep_alive.dart';
import 'generation_preset_store.dart';
import 'generated_preview_panel.dart';
import 'generation_history_page.dart';
import 'pixel_edition_preferences.dart';
import 'pixel_settings_page.dart';
import 'native_engine_v2_platform.dart';

int _nativeEngineV2AndroidApiLevel = 0;

Future<void> main() async {
  // Keep the existing engine available for editing tools and fallback.
  WidgetsFlutterBinding.ensureInitialized();
  FFIBindings.initializeBindings('CPU');
  _nativeEngineV2AndroidApiLevel =
      await NativeEngineV2Platform.androidApiLevel();
  await PixelEditionPreferences.instance.load();
  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

// Add WidgetsBindingObserver to listen for app lifecycle changes
class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  bool _hasPermission = false;
  bool _isLoading = true; // Track initial loading state

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkPermissionStatus();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Re-check permission when app resumes
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkPermissionStatus();
    }
  }

  Future<void> _checkPermissionStatus() async {
    // Don't show loading indicator on subsequent checks (e.g., after resuming)
    // Only show it during the initial initState check.
    if (mounted && _isLoading) {
      setState(() {
        // Keep isLoading true until check is complete
      });
    }

    final status = await Permission.manageExternalStorage.status;
    if (mounted) {
      // Check if the widget is still mounted before calling setState
      setState(() {
        _hasPermission = status.isGranted;
        _isLoading = false; // Mark loading as complete
      });
    }
    // If permission is denied and we are not loading anymore, prompt the user.
    // Avoid prompting immediately on first load if denied, let the UI show first.
    if (!_hasPermission && !_isLoading) {
      // Optionally, you could automatically trigger the request here,
      // but it's often better UX to let the user click a button.
      // _requestPermission();
    }
  }

  // Removed unused _requestPermission function

  // Function to request the MANAGE_EXTERNAL_STORAGE permission
  // This usually opens the specific system screen for this permission.
  Future<void> _requestManageStoragePermission() async {
    await Permission.manageExternalStorage.request();
    // Re-check status after the user potentially interacts with the settings screen
    _checkPermissionStatus();
  }

  @override
  Widget build(BuildContext context) {
    final preferences = PixelEditionPreferences.instance;
    return AnimatedBuilder(
      animation: preferences,
      builder: (context, _) => ShadApp(
        theme: preferences.themeFor(Brightness.light),
        darkTheme: preferences.themeFor(Brightness.dark),
        themeMode: preferences.themeMode,
        home: _isLoading
            ? const Scaffold(
                body: Center(
                    child:
                        CircularProgressIndicator())) // Show loading indicator initially
            : _hasPermission
                ? const StableDiffusionApp()
                : PermissionRequiredScreen(
                    onRequestPermission:
                        _requestManageStoragePermission), // Pass the request function
      ),
    );
  }
}

// New Screen to show when permission is denied
class PermissionRequiredScreen extends StatelessWidget {
  final VoidCallback onRequestPermission;

  const PermissionRequiredScreen(
      {super.key, required this.onRequestPermission});

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    return Scaffold(
      backgroundColor: theme.colorScheme.background,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Icon(
                Icons.folder_off_outlined, // Or another relevant icon
                size: 80,
                color: theme.colorScheme.primary.withOpacity(0.7),
              ),
              const SizedBox(height: 24),
              Text(
                'Storage Permission Required',
                style: theme.textTheme.h2.copyWith(fontWeight: FontWeight.bold),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              Text(
                'This app needs permission to read and write files (including models) in storage to function correctly. Please grant the "All files access" permission in the app settings.',
                style: theme.textTheme.p,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 32),
              ShadButton(
                onPressed: onRequestPermission, // Use the passed function
                child: const Text('Grant Permission'), // Changed button text
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class StableDiffusionApp extends StatefulWidget {
  const StableDiffusionApp({super.key});
  @override
  State<StableDiffusionApp> createState() => _StableDiffusionAppState();
}

// Custom widget for looping dot animation
class LoadingDotsAnimation extends StatefulWidget {
  final String loadingText;
  final TextStyle? style;
  final Duration duration;

  const LoadingDotsAnimation({
    super.key,
    required this.loadingText,
    this.style,
    this.duration = const Duration(milliseconds: 1200), // Total loop duration
  });

  @override
  State<LoadingDotsAnimation> createState() => _LoadingDotsAnimationState();
}

class _LoadingDotsAnimationState extends State<LoadingDotsAnimation>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.duration,
    )..repeat(reverse: true); // Make the animation loop back and forth
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        // Calculate dots: 1 to 4 dots (value goes 0 -> 1 -> 0)
        // Map value (0.0 to 1.0) to dot count (1 to 4)
        final dotCount = (_controller.value * 3).floor() + 1;

        return Text(
          '${widget.loadingText}${'.' * dotCount}',
          style: widget.style,
        );
      },
    );
  }
}

class _StableDiffusionAppState extends State<StableDiffusionApp>
    with SingleTickerProviderStateMixin {
  final GenerationPresetStore _presetStore = GenerationPresetStore();
  final ScrollController _scrollController =
      ScrollController(); // Add ScrollController
  Timer? _modelErrorTimer;
  Timer? _errorMessageTimer;
  StableDiffusionProcessor? _processor;
  Image? _generatedImage;
  ui.Image? _livePreviewImage;
  int? _livePreviewStep;
  bool _isLivePreviewVisible = true;
  String _livePreviewStatus = 'Waiting for the first V2 preview frame…';
  bool _isGeneratedImageVisible = true;
  final Stopwatch _generationStopwatch = Stopwatch();
  double? _stepsPerSecond;
  bool isModelLoading = false;
  bool isGenerating = false;
  // Status messages
  String _message = '';
  String _loraMessage = '';
  String _taesdMessage = '';
  String _taesdError = '';
  String _ramUsage = '';
  String _progressMessage = '';
  String _totalTime = '';
  int _cores = 0;
  int _cpuThreads = 0; // 0 keeps the original native automatic default
  List<String> _loraNames = [];
  final TextEditingController _promptController = TextEditingController();
  final TextEditingController _negativePromptController = TextEditingController();
  final Map<String, OverlayEntry?> _overlayEntries = {};
  final GlobalKey _promptFieldKey = GlobalKey();
  final Map<String, GlobalKey> _loraKeys = {};
  // UI State variables
  bool useTAESD = false;
  bool useVAETiling = false;
  double clipSkip = 0; // Existing, used for new accordion
  double eta = 0.0; // New state for eta slider
  double guidance = 3.5; // New state for guidance slider
  double slgScale = 0.0; // New state for slg-scale slider
  String skipLayersText = ''; // New state for skip-layers text field
  double skipLayerStart = 0.01; // New state for skip-layer-start slider
  double skipLayerEnd = 0.2; // New state for skip-layer-end slider
  final TextEditingController _skipLayersController =
      TextEditingController(); // Controller for skip-layers input
  String? _skipLayersErrorText; // Error text for skip-layers validation

  bool useVAE = false;
  String samplingMethod = 'euler_a';
  double cfg = 7;
  int steps = 25;
  int width = 512;
  int height = 512;
  String seed = "-1";
  int _batchCount = 1;
  int _batchTotal = 1;
  int _batchIndex = 0;
  int _batchRemaining = 0;
  Map<String, dynamic>? _batchRequest;
  String prompt = '';
  String negativePrompt = '';
  double progress = 0;
  String status = '';
  Map<String, bool> loadedComponents = {};
  String loadingText = '';
  String _loadingError =
      ''; // Consolidated error message for model/taesd/controlnet
  String _loadingErrorType =
      ''; // To track which component failed ('model', 'taesd', 'controlnet')
  Timer? _loadingErrorTimer; // Timer to clear the loading error
  List<String> _generationLogs = []; // To store logs for the last generation
  bool _showLogsButton = false; // To control visibility of the log button
  bool _isDiffusionModelType = false; // Added state for the new switch
  String _selectedBackend = 'V2 Vulkan (Experimental)';
  final List<String> _availableBackends = [
    'V2 Vulkan (Experimental)',
    'V2 CPU (Experimental)',
    'CPU',
    'Vulkan',
    'OpenCL',
  ];

  void _applyBackendSelection(String selection) {
    if (selection.startsWith('V2 ')) {
      setState(() {
        _selectedBackend = selection;
      });
      developer.log('Selected experimental native engine: $selection');
      return;
    }

    FFIBindings.initializeBindings(selection);
    setState(() {
      _selectedBackend = FFIBindings.getCurrentBackend();
      _cores = FFIBindings.getCores();
    });
    developer.log('Selected legacy backend: $_selectedBackend');
  }

  void _showTemporaryError(String error) {
    _errorMessageTimer?.cancel();
    setState(() {
      _taesdError = error;
    });
    _errorMessageTimer = Timer(const Duration(seconds: 10), () {
      setState(() {
        _taesdError = '';
      });
    });
  }

  String _currentModelName() {
    final modelPath = _processor?.modelPath;
    if (modelPath == null || modelPath.isEmpty) return 'No model loaded';
    return modelPath.split(Platform.pathSeparator).last;
  }

  void _showPresetNotice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  Future<void> _saveGenerationPreset() async {
    if (isGenerating || isModelLoading) return;

    final nameController = TextEditingController();
    final presetName = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Save generation preset'),
        content: TextField(
          controller: nameController,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Preset name',
            hintText: 'e.g. Realistic portrait',
          ),
          onSubmitted: (value) =>
              Navigator.of(dialogContext).pop(value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(nameController.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    nameController.dispose();

    if (!mounted || presetName == null || presetName.trim().isEmpty) return;

    final preset = GenerationPreset(
      name: presetName.trim(),
      modelName: _currentModelName(),
      createdAt: DateTime.now(),
      settings: {
        'generationMode': 'text-to-image',
        'samplingMethod': samplingMethod,
        'cfg': cfg,
        'steps': steps,
        'width': width,
        'height': height,
        'seed': seed,
        'eta': eta,
        'guidance': guidance,
        'slgScale': slgScale,
        'skipLayersText': skipLayersText,
        'skipLayerStart': skipLayerStart,
        'skipLayerEnd': skipLayerEnd,
        'clipSkip': clipSkip,
        'controlStrength': controlStrength,
      },
    );

    try {
      await _presetStore.save(preset);
      _showPresetNotice('Preset "\${preset.name}" saved.');
    } catch (error) {
      _showPresetNotice('Could not save preset: $error');
    }
  }

  Future<void> _loadGenerationPreset() async {
    if (isGenerating || isModelLoading) return;

    try {
      final presets = await _presetStore.loadForMode('text-to-image');
      if (!mounted) return;
      if (presets.isEmpty) {
        _showPresetNotice('No saved presets yet. Save one first.');
        return;
      }

      final selectedPreset = await showDialog<GenerationPreset>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Load generation preset'),
          content: SizedBox(
            width: 360,
            height: 340,
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: presets.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final preset = presets[index];
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(preset.name),
                  subtitle: Text(
                    preset.modelName.isEmpty
                        ? 'Model not recorded'
                        : 'Saved with \${preset.modelName}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () =>
                      Navigator.of(dialogContext).pop(preset),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
          ],
        ),
      );

      if (!mounted || selectedPreset == null) return;

      final values = selectedPreset.settings;
      double readDouble(String key, double fallback) =>
          (values[key] as num?)?.toDouble() ?? fallback;
      int readInt(String key, int fallback) =>
          (values[key] as num?)?.toInt() ?? fallback;
      String readString(String key, String fallback) =>
          values[key] is String ? values[key] as String : fallback;

      setState(() {
        samplingMethod =
            readString('samplingMethod', samplingMethod);
        cfg = readDouble('cfg', cfg);
        steps = readInt('steps', steps);
        width = readInt('width', width);
        height = readInt('height', height);
        seed = readString('seed', seed);
        eta = readDouble('eta', eta);
        guidance = readDouble('guidance', guidance);
        slgScale = readDouble('slgScale', slgScale);
        skipLayersText = readString('skipLayersText', skipLayersText);
        _skipLayersController.text = skipLayersText;
        skipLayerStart = readDouble('skipLayerStart', skipLayerStart);
        skipLayerEnd = readDouble('skipLayerEnd', skipLayerEnd);
        clipSkip = readDouble('clipSkip', clipSkip);
        controlStrength = readDouble('controlStrength', controlStrength);
      });

      final currentModel = _currentModelName();
      if (selectedPreset.modelName.isNotEmpty &&
          selectedPreset.modelName != 'No model loaded' &&
          currentModel != selectedPreset.modelName) {
        _showPresetNotice(
          'Preset loaded. It was saved with \${selectedPreset.modelName}; '
          'your current model is $currentModel. The model was not changed.',
        );
      } else {
        _showPresetNotice('Preset "\${selectedPreset.name}" loaded.');
      }
    } catch (error) {
      _showPresetNotice('Could not load presets: $error');
    }
  }

  // Path variables
  String? _taesdPath;
  String? _loraPath;
  String? _clipLPath;
  String? _clipGPath;
  String? _t5xxlPath;
  String? _vaePath;
  String? _embedDirPath;
  String? _controlNetPath; // Add this
  File? _controlImage; // Add this
  Uint8List? _controlRgbBytes; // Add this
  int? _controlWidth; // Add this
  int? _controlHeight; // Add this
  bool useControlNet = false; // Add this
  bool useControlImage = false; // Add this
  bool useCanny = false; // Add this
  double controlStrength = 0.9;
  CannyProcessor? _cannyProcessor;
  bool isCannyProcessing = false;
  Image? _cannyImage;
  String _controlImageProcessingMode = 'Resize'; // 'Resize' or 'Crop'

  final List<String> samplingMethods = const [
    'euler_a',
    'euler',
    'heun',
    'dpm2',
    'dmp ++2s_a',
    'dmp++2m',
    'dpm++2mv2',
    'ipndm',
    'ipndm_v',
    'lcm',
    'ddim_trailing', // New sampler
    'tcd' // New sampler
  ];

  List<int> getWidthOptions() {
    List<int> opts = [];
    // 128 to 512 (inclusive)
    for (int i = 128; i <= 512; i += 64) {
      opts.add(i);
    }
    // 576 to 1024 (inclusive)
    for (int i = 576; i <= 1024; i += 64) {
      opts.add(i);
    }
    return opts;
  }

  List<int> getHeightOptions() {
    return getWidthOptions();
  }

  @override
  void initState() {
    super.initState();
    // Ensure bindings are initialized before getting cores
    // FFIBindings.initializeBindings(_selectedBackend); // Moved to main()
    _cores = FFIBindings.getCores();
    _cpuThreads = PixelEditionPreferences.instance.effectiveCpuThreads;
    _cannyProcessor = CannyProcessor();
    _cannyProcessor!.init();

    _cannyProcessor!.loadingStream.listen((loading) {
      setState(() {
        isCannyProcessing = loading;
      });
    });

    _cannyProcessor!.imageStream.listen((image) async {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);

      setState(() {
        _cannyImage = Image.memory(bytes!.buffer.asUint8List());
      });
    });
  }

  @override
  void dispose() {
    unawaited(GenerationKeepAlive.stop());
    _errorMessageTimer?.cancel(); // Keep for non-loading TAESD errors if needed
    _loadingErrorTimer?.cancel(); // Cancel the general loading error timer
    _processor?.dispose();
    _cannyProcessor?.dispose();
    _promptController.dispose();
    _negativePromptController.dispose();
    _skipLayersController.dispose(); // Dispose the new controller
    _scrollController.dispose(); // Dispose ScrollController
    _livePreviewImage?.dispose();
    _livePreviewImage = null;
    super.dispose();
  }

  Future<String> getModelDirectory() async {
    final directory = Directory('/storage/emulated/0/Local Diffusion/Models');
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    return directory.path;
  }

  Uint8List _ensureRgbFormat(Uint8List bytes, int width, int height) {
    // If the bytes length matches a 3-channel image, assume it's already in RGB format
    if (bytes.length == width * height * 3) {
      return bytes;
    }

    // If it's a grayscale image (1 channel)
    if (bytes.length == width * height) {
      final rgbBytes = Uint8List(width * height * 3);
      for (int i = 0; i < width * height; i++) {
        // Convert grayscale to RGB by duplicating the value to all channels
        rgbBytes[i * 3] = bytes[i];
        rgbBytes[i * 3 + 1] = bytes[i];
        rgbBytes[i * 3 + 2] = bytes[i];
      }
      return rgbBytes;
    }

    // If it's already in a different format, log the issue
    print(
        "Warning: Unexpected image format. Expected 1 or 3 channels, got: ${bytes.length / (width * height)} channels");

    // As a fallback, try to interpret it as is
    return bytes;
  }

  Future<void> _processCannyImage() async {
    if (_controlImage == null) return;

    final bytes = await _controlImage!.readAsBytes();
    final decodedImage = img.decodeImage(bytes);

    if (decodedImage == null) {
      _showTemporaryError('Failed to decode image');
      return;
    }

    // Convert to RGB format (3 channels)
    final rgbBytes = Uint8List(decodedImage.width * decodedImage.height * 3);
    int rgbIndex = 0;

    for (int y = 0; y < decodedImage.height; y++) {
      for (int x = 0; x < decodedImage.width; x++) {
        final pixel = decodedImage.getPixel(x, y);
        rgbBytes[rgbIndex] = pixel.r.toInt();
        rgbBytes[rgbIndex + 1] = pixel.g.toInt();
        rgbBytes[rgbIndex + 2] = pixel.b.toInt();
        rgbIndex += 3;
      }
    }

    // Process with Canny
    await _cannyProcessor!.processImage(
      rgbBytes,
      decodedImage.width,
      decodedImage.height,
      CannyParameters(
        highThreshold: 100.0,
        lowThreshold: 50.0,
        weak: 1.0,
        strong: 255.0,
        inverse: false,
      ),
    );
  }

  void _initializeProcessor(String modelPath, bool useFlashAttention,
      SDType modelType, Schedule schedule, [int? cpuThreads]) {
    // Preserve the current choice when an existing model component is reloaded.
    // A value of 0 is an explicit choice to restore the original automatic mode.
    final configuredCpuThreads = cpuThreads ?? _cpuThreads;
    setState(() {
      isModelLoading = true;
      _cpuThreads = configuredCpuThreads;
      loadingText = 'Loading Model...'; // Set loading text immediately
    });
    _processor?.dispose();
    _processor = StableDiffusionProcessor(
      // Removed backend: _selectedBackend,
      modelPath: modelPath,
      useFlashAttention: useFlashAttention,
      modelType: modelType,
      schedule: schedule,
      cpuThreads: configuredCpuThreads,
      useNativeEngineV2: _selectedBackend.startsWith('V2 '),
      nativeEngineV2Backend:
          _selectedBackend.contains('CPU') ? 'cpu' : 'vulkan',
      androidApiLevel: _nativeEngineV2AndroidApiLevel,
      nativeEngineV2Library: 'libpixel-stable-diffusion-v2-vulkan.so',
      livePreviewEnabled: PixelEditionPreferences.instance.liveSamplingPreview,
      loraPath: _loraPath,
      taesdPath: _taesdPath,
      useTinyAutoencoder: useTAESD,
      clipLPath: _clipLPath,
      clipGPath: _clipGPath,
      t5xxlPath: _t5xxlPath,
      vaePath: _vaePath,
      embedDirPath: _embedDirPath,
      clipSkip: clipSkip.toInt(), // Passed from state
      vaeTiling: useVAETiling, // Passed from state
      controlNetPath: _controlNetPath,
      controlImageData: _controlRgbBytes,
      controlImageWidth: _controlWidth,
      controlImageHeight: _controlHeight,
      controlStrength: controlStrength,
      isDiffusionModelType: _isDiffusionModelType,
      // Note: Other new params (eta, guidance, etc.) are generation-time only
      // and don't need to be passed during initialization via newSdCtx.
      onModelLoaded: () {
        setState(() {
          isModelLoading = false;
          _message = 'Model initialized successfully';
          loadedComponents['Model'] = true;
          loadingText = '';
          _loadingError = ''; // Clear any previous loading errors on success
          _loadingErrorType = '';
          _loadingErrorTimer?.cancel();
        });
      },
      onLog: (log) {
        // Handle RAM usage log
        if (log.message.contains('total params memory size')) {
          final regex = RegExp(r'total params memory size = ([\d.]+)MB');
          final match = regex.firstMatch(log.message);
          if (match != null) {
            setState(() {
              _ramUsage = 'Total RAM: ${match.group(1)}MB';
            });
          }
        }

        // Check for error messages passed via the log stream (as implemented in processor)
        if (log.level == -1 && log.message.startsWith("Error (")) {
          final errorMatch =
              RegExp(r'Error \((.*?)\): (.*)').firstMatch(log.message);
          if (errorMatch != null) {
            final errorType = errorMatch.group(1)!;
            final errorMessage = errorMatch.group(2)!;
            _handleLoadingError(errorType, errorMessage);
          }
        } else {
          // Log other messages normally
          developer.log(log.message);
        }
      },
      onProgress: (progress) {
        final previewBytes = progress.previewRgba;
        final previewWidth = progress.previewWidth;
        final previewHeight = progress.previewHeight;
        if (previewBytes != null &&
            previewWidth != null &&
            previewHeight != null &&
            previewWidth > 0 &&
            previewHeight > 0 &&
            previewBytes.length == previewWidth * previewHeight * 4) {
          ui.decodeImageFromPixels(
            previewBytes,
            previewWidth,
            previewHeight,
            ui.PixelFormat.rgba8888,
            (previewImage) {
              if (!mounted || !isGenerating) {
                previewImage.dispose();
                return;
              }
              final previous = _livePreviewImage;
              setState(() {
                _livePreviewImage = previewImage;
                _livePreviewStep = progress.step;
              });
              if (previous != null) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  previous.dispose();
                });
              }
            },
          );
        }
        setState(() {
          final elapsedMicros = _generationStopwatch.elapsedMicroseconds;
          _stepsPerSecond = elapsedMicros > 0
              ? progress.step * 1000000 / elapsedMicros
              : null;
          this.progress = progress.progress;
          if (progress.previewError != null) {
            _livePreviewStatus = 'Preview error: ${progress.previewError}';
          } else if (progress.previewStatus == 'unavailable' &&
              _livePreviewImage == null) {
            _livePreviewStatus =
                'No preview frame received. This model may not support the current projection preview.';
          } else if (progress.previewStatus == 'ready') {
            _livePreviewStatus = 'Preview frame received.';
          }
          status =
              'Generating image... ${(progress.progress * 100).toInt()}% • Step ${progress.step}/${progress.totalSteps} • ${progress.time.toStringAsFixed(1)}s';
        });
      },
    );

    // Listen for the collected logs after generation
    _processor!.logListStream.listen((logs) {
      setState(() {
        _generationLogs = logs;
      });
    });

    _processor!.generationResultStream.listen((result) async {
      final ui.Image image = result['image'];
      final String? generationTime = result['generationTime'];
      final request = _batchRequest;
      final hasNext = _batchRemaining > 0;
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);

      _generationStopwatch.stop();
      if (!hasNext) {
        await GenerationKeepAlive.stop();
      }

      final savedPrompt = (request?['prompt'] as String?) ?? prompt;
      final savedWidth = (request?['width'] as int?) ?? width;
      final savedHeight = (request?['height'] as int?) ?? height;
      final savedSamplerIndex = (request?['sampleMethod'] as int?) ?? 0;
      final savedSampler = SampleMethod.values.firstWhere(
        (method) => method.index == savedSamplerIndex,
        orElse: () => SampleMethod.EULER_A,
      );

      final previousLivePreview = _livePreviewImage;
      setState(() {
        isGenerating = hasNext;
        _livePreviewImage = null;
        _livePreviewStep = null;
        _generatedImage = Image.memory(bytes!.buffer.asUint8List());
        _isGeneratedImageVisible = true;
        status = hasNext
            ? 'Variant ${_batchIndex + 1}/$_batchTotal saved • preparing next'
            : (generationTime != null
                ? 'Generation completed in $generationTime'
                : 'Generation complete');
        _showLogsButton = !hasNext;
      });
      if (previousLivePreview != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          previousLivePreview.dispose();
        });
      }

      await _processor!.saveGeneratedImage(
        image,
        savedPrompt,
        savedWidth,
        savedHeight,
        savedSampler,
        generationMode: 'Text to Image',
        negativePrompt: (request?['negativePrompt'] as String?) ?? negativePrompt,
        cfgScale: (request?['cfgScale'] as num?)?.toDouble() ?? cfg,
        guidance: (request?['guidance'] as num?)?.toDouble() ?? guidance,
        steps: (request?['sampleSteps'] as int?) ?? steps,
        clipSkip: (request?['clipSkip'] as int?) ?? clipSkip.toInt(),
      );

      if (hasNext) {
        _batchRemaining--;
        _batchIndex++;
        await _runNextBatchImage();
      } else {
        _batchRequest = null;
        _batchIndex = 0;
        _batchRemaining = 0;
        _batchTotal = 1;
      }
    });
  }

  /// Sends one image from the current sequential batch to the already-loaded model.
  /// Each result is saved before the next request is sent, keeping peak memory
  /// close to a normal single-image generation.
  Future<void> _runNextBatchImage() async {
    final request = _batchRequest;
    final processor = _processor;
    if (!mounted || request == null || processor == null) {
      _batchRequest = null;
      _batchRemaining = 0;
      _batchIndex = 0;
      _batchTotal = 1;
      if (mounted) {
        setState(() {
          isGenerating = false;
          status = 'Batch stopped';
        });
      }
      await GenerationKeepAlive.stop();
      return;
    }

    final baseSeed = request['seed'] as int;
    final nextSeed = baseSeed == -1 ? -1 : baseSeed + _batchIndex;

    if (_batchIndex == 0) {
      await GenerationKeepAlive.start();
    }

    _generationStopwatch
      ..reset()
      ..start();
    _stepsPerSecond = null;

    if (_batchIndex > 0) {
      setState(() {
        progress = 0;
        status = 'Generating variant ${_batchIndex + 1}/$_batchTotal...';
        _generationLogs = [];
        _showLogsButton = false;
      });
    }

    try {
      await processor.generateImage(
        prompt: request['prompt'] as String,
        negativePrompt: request['negativePrompt'] as String,
        cfgScale: request['cfgScale'] as double,
        sampleSteps: request['sampleSteps'] as int,
        width: request['width'] as int,
        height: request['height'] as int,
        seed: nextSeed,
        sampleMethod: request['sampleMethod'] as int,
        clipSkip: request['clipSkip'] as int,
        eta: request['eta'] as double,
        guidance: request['guidance'] as double,
        slgScale: request['slgScale'] as double,
        skipLayersText: request['skipLayersText'] as String?,
        skipLayerStart: request['skipLayerStart'] as double,
        skipLayerEnd: request['skipLayerEnd'] as double,
        controlImageData: request['controlImageData'] as Uint8List?,
        controlImageWidth: request['controlImageWidth'] as int?,
        controlImageHeight: request['controlImageHeight'] as int?,
        controlStrength: request['controlStrength'] as double,
        batchCount: 1,
      );
    } catch (error) {
      _batchRequest = null;
      _batchRemaining = 0;
      _batchIndex = 0;
      _batchTotal = 1;
      await GenerationKeepAlive.stop();
      if (mounted) {
        setState(() {
          isGenerating = false;
          status = 'Batch generation stopped: $error';
        });
      }
    }
  }

  // New method to handle loading errors centrally
  void _handleLoadingError(String errorType, String errorMessage) {
    unawaited(GenerationKeepAlive.stop());
    _loadingErrorTimer?.cancel(); // Cancel previous timer if any

    // Call the central reset function
    _resetState(); // Call the new reset function

    // Set the specific error message for loading failure
    _processor?.dispose();

    setState(() {
      _loadingError = errorMessage; // Display the specific error
      _loadingErrorType = errorType; // Store error type if needed elsewhere

      // Handle generation-specific errors separately if needed
      if (errorType == 'generationError') {
        _generationStopwatch.stop();
        status = 'Generation failed: $errorMessage';
        isGenerating = false; // Stop generation indicator
      } else {
        // For loading errors, clear status too
        status = '';
        progress = 0;
      }

      // Clear the error message after a delay
      _loadingErrorTimer = Timer(const Duration(seconds: 10), () {
        if (mounted) {
          // Check if the widget is still in the tree
          setState(() {
            _loadingError = '';
            _loadingErrorType = '';
          });
        }
      });
    });
  }

  // Central function to reset the state
  void _resetState() {
    _processor?.dispose(); // Dispose the processor if it exists
    _batchRequest = null;
    _batchRemaining = 0;
    _batchIndex = 0;
    _batchTotal = 1;

    setState(() {
      _processor = null; // Set processor to null
      isModelLoading = false; // Stop loading indicator
      isGenerating = false; // Stop generation indicator
      loadingText = ''; // Clear loading text
      _loadingError = ''; // Clear loading error
      _loadingErrorType = '';
      _loadingErrorTimer?.cancel(); // Cancel timer if active

      // Clear all loaded component indicators
      loadedComponents.clear();
      // Reset all paths
      _taesdPath = null;
      _loraPath = null;
      _clipLPath = null;
      _clipGPath = null;
      _t5xxlPath = null;
      _vaePath = null;
      _embedDirPath = null;
      _controlNetPath = null;
      // Reset related flags
      useTAESD = false;
      useVAE = false;
      useVAETiling = false;
      useControlNet = false;
      useControlImage = false;
      useCanny = false;
      // Reset other related state
      _loraNames = [];
      _ramUsage = ''; // Clear RAM usage display
      _controlImage = null;
      _controlRgbBytes = null;
      _controlWidth = null;
      _controlHeight = null;
      _cannyImage = null;
      _message = ''; // Clear success messages too
      _taesdMessage = '';
      _loraMessage = '';
      _taesdError = ''; // Clear TAESD specific errors
      _errorMessageTimer?.cancel();
      status = ''; // Clear generation status
      progress = 0; // Reset progress
      _generatedImage = null; // Clear generated image
      final previousLivePreview = _livePreviewImage;
      _livePreviewImage = null;
      _livePreviewStep = null;
      _isLivePreviewVisible = true;
      if (previousLivePreview != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          previousLivePreview.dispose();
        });
      }
      _isGeneratedImageVisible = true; // Reset preview visibility
      _generationStopwatch
        ..stop()
        ..reset();
      _stepsPerSecond = null;
      _generationLogs = []; // Clear logs
      _showLogsButton = false; // Hide log button

      // Reset UI elements (optional, but good practice)
      _promptController.clear();
      prompt = '';
      negativePrompt = '';
      // Reset advanced options to defaults if needed
      // clipSkip = 0;
      // eta = 0.0;
      // guidance = 3.5;
      // slgScale = 0.0;
      // skipLayersText = '';
      // _skipLayersController.clear();
      // skipLayerStart = 0.01;
      // skipLayerEnd = 0.2;
      // samplingMethod = 'euler_a';
      // cfg = 7;
      // steps = 25;
      // width = 512;
      // height = 512;
      // seed = "-1";
      // controlStrength = 0.9;
      // _controlImageProcessingMode = 'Resize';
      // _isDiffusionModelType = false;
    });
  }

  // Removed simulateLoading as it's not relevant to the core task

  void showModelLoadDialog() {
    String selectedQuantization = 'NONE';
    String selectedSchedule = 'DEFAULT';
    int selectedCpuThreads = PixelEditionPreferences.instance.effectiveCpuThreads;
    bool useFlashAttention = false;
    String? flashAttentionError; // Added state for error message

    final List<String> quantizationOptions = [
      'NONE',
      'Q8_0',
      'Q8_1',
      'Q8_K',
      'Q6_K',
      'Q5_0',
      'Q5_1',
      'Q5_K',
      'Q4_0',
      'Q4_1',
      'Q4_K',
      'Q3_K',
      'Q2_K'
    ];

    final List<String> scheduleOptions = [
      'DEFAULT',
      'DISCRETE',
      'KARRAS',
      'EXPONENTIAL',
      'AYS'
    ];

    showShadDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => ShadDialog.alert(
          constraints: const BoxConstraints(maxWidth: 300),
          title: const Text('Load Model Settings'),
          description: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SettingHelp(
                message: 'Quantization reduces model weight precision to save RAM and memory bandwidth. Smaller formats can load more easily, but may reduce image quality. NONE keeps the original precision when supported.',
                child: Row(
                  children: [
                    const Text('Quantization Type:'),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ShadSelect<String>(
                        placeholder: Text(selectedQuantization),
                        onChanged: (value) => setState(
                            () => selectedQuantization = value ?? 'NONE'),
                        options: quantizationOptions
                            .map((type) => ShadOption(value: type, child: Text(type)))
                            .toList(),
                        selectedOptionBuilder: (context, value) => Text(value),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              SettingHelp(
                message: 'The noise schedule controls how noise levels are distributed across sampling. DEFAULT is the safest starting point; alternative schedules are sampler/model dependent and may change output or compatibility.',
                child: Row(
                  children: [
                    const Text('Schedule:'),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ShadSelect<String>(
                        placeholder: Text(selectedSchedule),
                        onChanged: (value) =>
                            setState(() => selectedSchedule = value ?? 'DEFAULT'),
                        options: scheduleOptions
                            .map((schedule) => ShadOption(value: schedule, child: Text(schedule)))
                            .toList(),
                        selectedOptionBuilder: (context, value) => Text(value),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              SettingHelp(
                message: 'How many inference worker threads the native engine uses. Auto preserves the original setting. Manual values can help find a better balance, but more threads are not always faster and can increase heat or memory pressure.',
                child: Row(
                  children: [
                    const Text('CPU Threads:'),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ShadSelect<int>(
                        placeholder: Text(selectedCpuThreads == 0
                            ? 'Auto (original default)'
                            : '$selectedCpuThreads threads'),
                        onChanged: (value) => setState(
                            () => selectedCpuThreads = value ?? 0),
                        options: [
                          const ShadOption(value: 0, child: Text('Auto (original default)')),
                          ...List.generate(
                            _cores > 0 ? _cores : 8,
                            (index) => ShadOption(
                              value: index + 1,
                              child: Text('${index + 1} threads'),
                            ),
                          ),
                        ],
                        selectedOptionBuilder: (context, value) =>
                            Text(value == 0 ? 'Auto' : '$value threads'),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              SettingHelp(
                message: 'This is thread count, not CPU affinity. Android still decides which actual cores run each thread; the app does not pin threads or change CPU frequencies.',
                child: const Text(
                  'Auto keeps the original native thread setting. Manual values change thread count only; Android still schedules threads across CPU cores.',
                  style: TextStyle(fontSize: 11),
                ),
              ),
              const SizedBox(height: 16),
              SettingHelp(
                message: 'Flash Attention uses a more memory-efficient attention implementation on supported backends. In this app it is currently limited to the CPU backend. If unavailable or unstable for a model, leave it off.',
                child: ShadSwitch(
                  value: useFlashAttention,
                  onChanged: (v) {
                    if (_selectedBackend != 'CPU' && v) {
                      setState(() {
                        flashAttentionError =
                            'Flash Attention is supported only on CPU';
                      });
                    } else {
                      setState(() {
                        useFlashAttention = v;
                        flashAttentionError = null;
                      });
                    }
                  },
                  label: const Text('Use Flash Attention'),
                ),
              ),
              // Display error message if it exists
              if (flashAttentionError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8.0),
                  child: Text(
                    flashAttentionError!,
                    style: TextStyle(
                      color: ShadTheme.of(context)
                          .colorScheme
                          .destructive, // Use theme's destructive color
                      fontSize: 12,
                    ),
                  ),
                ),
            ],
          ),
          actions: [
            ShadButton.outline(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            ShadButton(
              enabled: !(isModelLoading || isGenerating),
              onPressed: () async {
                final modelDirPath = await getModelDirectory();
                final selectedDir = await FilePicker.platform
                    .getDirectoryPath(initialDirectory: modelDirPath);

                if (selectedDir != null) {
                  final directory = Directory(selectedDir);
                  final files = directory.listSync();
                  final modelFiles = files
                      .whereType<File>()
                      .where((file) =>
                          file.path.endsWith('.safetensors') ||
                          file.path.endsWith('.ckpt') ||
                          file.path.endsWith('.gguf'))
                      .toList();

                  if (modelFiles.isNotEmpty) {
                    final selectedModel = await showShadDialog<String>(
                      context: context,
                      builder: (BuildContext context) {
                        return ShadDialog.alert(
                          constraints: const BoxConstraints(
                              maxWidth: 400), // Increased dialog width
                          title: const Text('Select Model'),
                          description: SizedBox(
                            height: 300,
                            child: Material(
                              color: Colors.transparent,
                              child: ShadTable.list(
                                header: const [
                                  ShadTableCell.header(
                                    child: Text('Model',
                                        style: TextStyle(fontSize: 16)),
                                  ),
                                  ShadTableCell.header(
                                    alignment: Alignment.centerRight,
                                    child: Text('Size',
                                        style: TextStyle(fontSize: 16)),
                                  ),
                                ],
                                columnSpanExtent: (index) {
                                  if (index == 0) {
                                    return const FixedTableSpanExtent(
                                        250); // Wider model name column
                                  }
                                  if (index == 1) {
                                    return const FixedTableSpanExtent(
                                        80); // Size column
                                  }
                                  return null;
                                },
                                children: modelFiles
                                    .asMap()
                                    .entries
                                    .map(
                                      (entry) => [
                                        ShadTableCell(
                                          child: GestureDetector(
                                            onTap: () => Navigator.pop(
                                                context, entry.value.path),
                                            child: Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      vertical:
                                                          12.0), // Taller rows
                                              child: Text(
                                                entry.value.path
                                                    .split('/')
                                                    .last,
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w500,
                                                  fontSize: 14,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                        ShadTableCell(
                                          alignment: Alignment.centerRight,
                                          child: GestureDetector(
                                            onTap: () => Navigator.pop(
                                                context, entry.value.path),
                                            child: Text(
                                              '${(entry.value.lengthSync() / (1024 * 1024)).toStringAsFixed(1)} MB',
                                              style:
                                                  const TextStyle(fontSize: 12),
                                            ),
                                          ),
                                        ),
                                      ],
                                    )
                                    .toList(),
                              ),
                            ),
                          ),
                          actions: [
                            ShadButton.outline(
                              onPressed: () => Navigator.pop(context),
                              child: const Text('Cancel'),
                            ),
                          ],
                        );
                      },
                    );

                    if (selectedModel != null) {
                      setState(() => loadingText = 'Loading Model...');
                      final preferences = PixelEditionPreferences.instance;
                      final savedModelThreads =
                          preferences.modelThreadOverrideFor(selectedModel);
                      final globalProfileThreads =
                          preferences.effectiveCpuThreads;
                      final userSelectedManualThreads =
                          selectedCpuThreads != globalProfileThreads;
                      final selectedThreads = userSelectedManualThreads
                          ? selectedCpuThreads
                          : (savedModelThreads ?? selectedCpuThreads);
                      _initializeProcessor(
                        selectedModel,
                        useFlashAttention,
                        SDType.values.firstWhere(
                          (type) => type.displayName == selectedQuantization,
                          orElse: () => SDType.NONE,
                        ),
                        Schedule.values.firstWhere(
                          (s) => s.displayName == selectedSchedule,
                          orElse: () => Schedule.DISCRETE,
                        ),
                        selectedThreads,
                      );
                    }
                  }
                }
                Navigator.of(context).pop();
              },
              child: const Text('Load Model'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    return Scaffold(
      // Disable drawer drag gesture when loading or generating
      drawerEnableOpenDragGesture: !(isModelLoading || isGenerating),
      appBar: AppBar(
        // Explicitly add the leading menu button to control its state
        leading: Builder(
          builder: (context) => IconButton(
            icon: const Icon(Icons.menu),
            // Disable the button when loading or generating
            onPressed: (isModelLoading || isGenerating)
                ? null
                : () => Scaffold.of(context).openDrawer(),
            tooltip: MaterialLocalizations.of(context).openAppDrawerTooltip,
          ),
        ),
        title: const Text('Local Diffusion',
            style: TextStyle(fontWeight: FontWeight.bold)),
        backgroundColor: theme.colorScheme.background,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: 'MEGA cloud backup',
            icon: const Icon(Icons.cloud_upload_outlined),
            onPressed: (isGenerating || isModelLoading)
                ? null
                : () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const CloudBackupPage(),
                      ),
                    );
                  },
          ),
          IconButton(
            tooltip: 'Generation history',
            icon: const Icon(Icons.history),
            onPressed: (isGenerating || isModelLoading)
                ? null
                : () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const GenerationHistoryPage(),
                      ),
                    );
                  },
          ),

          // Add Unload button only if a model is loaded
          if (_processor != null)
            Padding(
              padding: const EdgeInsets.only(right: 8.0),
              // Wrap the button with a Tooltip widget
              child: Tooltip(
                message: 'Unload Model & Reset', // Use the message property
                child: ShadButton.ghost(
                  icon: const Icon(
                    LucideIcons
                        .powerOff, // Or LucideIcons.unload, LucideIcons.xCircle
                    size: 20,
                  ),
                  // Remove the invalid tooltip parameter from ShadButton.ghost
                  onPressed: (isModelLoading || isGenerating)
                      ? null // Disable if loading or generating
                      : () {
                          // Show confirmation dialog
                          showShadDialog(
                            context: context,
                            builder: (context) => ShadDialog.alert(
                              title: const Text('Confirm Unload'),
                              description: const Text(
                                  'Are you sure you want to unload the current model and reset all settings?'),
                              actions: [
                                ShadButton.outline(
                                  onPressed: () => Navigator.of(context).pop(),
                                  child: const Text('Cancel'),
                                ),
                                ShadButton.destructive(
                                  onPressed: () {
                                    Navigator.of(context).pop(); // Close dialog
                                    _resetState(); // Call the reset function
                                  },
                                  child: const Text('Confirm Unload'),
                                ),
                              ],
                            ),
                          );
                        },
                ),
              ),
            ),
        ],
      ),
      drawer: Drawer(
        width: 240, // Reduced width from default 304
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.horizontal(
              right: Radius.circular(4)), // Less round borders
        ),
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            const DrawerHeader(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color.fromRGBO(24, 89, 38, 1), // Teal
                    Color.fromARGB(255, 59, 128, 160), // Blue
                    Color(0xFF0a2335), // Dark Blue
                  ],
                ),
              ),
              child: Text(
                'Menu',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            ListTile(
              leading: const Icon(LucideIcons.type, size: 32),
              title: const Text(
                'Text to Image',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              tileColor: theme.colorScheme.secondary.withOpacity(0.2),
              onTap: () {
                Navigator.pop(context);
              },
            ),
            ListTile(
              leading: const Icon(LucideIcons.images, size: 32),
              title: const Text(
                'Image to Image',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              onTap: () {
                if (_processor != null) {
                  _processor!.dispose();
                  _processor = null;
                }
                Navigator.pop(context);
                Navigator.pushReplacement(
                  context,
                  MaterialPageRoute(builder: (context) => const Img2ImgPage()),
                );
              },
            ),
            ListTile(
              leading: const Icon(LucideIcons.imageUpscale, size: 32),
              title: const Text(
                'Upscaler',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              onTap: () {
                if (_processor != null) {
                  _processor!.dispose();
                  _processor = null;
                }
                Navigator.pop(context);
                Navigator.pushReplacement(
                  context,
                  MaterialPageRoute(
                    builder: (context) => UpscalerPage(
                      useNativeEngineV2: _selectedBackend.startsWith('V2 '),
                      nativeEngineV2Backend:
                          _selectedBackend.contains('CPU') ? 'cpu' : 'vulkan',
                      androidApiLevel: _nativeEngineV2AndroidApiLevel,
                    ),
                  ),
                );
              },
            ),
            ListTile(
              leading: const Icon(LucideIcons.aperture, size: 32),
              title: const Text('Photomaker',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              onTap: () {
                if (_processor != null) {
                  _processor!.dispose();
                  _processor = null;
                }
                Navigator.pop(context);
                Navigator.pushReplacement(
                  context,
                  MaterialPageRoute(
                      builder: (context) => const PhotomakerPage()),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.draw, size: 32),
              title: const Text('Scribble to Image',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              onTap: () {
                if (_processor != null) {
                  _processor!.dispose();
                  _processor = null;
                }
                Navigator.pop(context);
                Navigator.pushReplacement(
                  context,
                  MaterialPageRoute(builder: (context) => const ScribblePage()),
                );
              },
            ),
            ListTile(
              leading: const Icon(LucideIcons.palette, size: 32),
              title: const Text('Inpainting',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              onTap: () {
                if (_processor != null) {
                  _processor!.dispose();
                  _processor = null;
                }
                Navigator.pop(context);
                Navigator.pushReplacement(
                  context,
                  MaterialPageRoute(
                      builder: (context) => const InpaintingPage()),
                );
              },
            ),
            ListTile(
              leading: const Icon(LucideIcons.expand, size: 32),
              title: const Text('Outpainting',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              onTap: () {
                if (_processor != null) {
                  _processor!.dispose();
                  _processor = null;
                }
                Navigator.pop(context);
                Navigator.pushReplacement(
                  context,
                  MaterialPageRoute(
                      builder: (context) => const OutpaintingPage()),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.tune, size: 30),
              title: const Text(
                'Pixel Edition Settings',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              onTap: () {
                Navigator.pop(context);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const PixelSettingsPage(),
                  ),
                );
              },
            ),
          ],
        ),
      ),
      body: SingleChildScrollView(
        controller: _scrollController, // Attach ScrollController
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Display Loading Status / Success / Error Messages
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Display Loading Error FIRST if present
                  if (_loadingError.isNotEmpty)
                    Text.rich(
                      TextSpan(
                        children: [
                          const WidgetSpan(
                            child: Icon(
                              Icons.error_outline, // Error Icon
                              size: 20,
                              color: Colors.red,
                            ),
                            alignment: PlaceholderAlignment.middle,
                          ),
                          const WidgetSpan(child: SizedBox(width: 6)),
                          TextSpan(
                            text: _loadingError, // Display the error message
                            style: theme.textTheme.p.copyWith(
                              color: Colors.red,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    )
                        .animate()
                        .fadeIn(duration: const Duration(milliseconds: 300))
                        .shake(
                            hz: 4,
                            offset: const Offset(
                                2, 0)), // Use offset for shake amount
                  // Display Success Messages ONLY if NO loading error is active
                  if (_loadingError.isEmpty)
                    ...loadedComponents.entries.map((entry) => Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: '${entry.key} loaded ',
                                style: theme.textTheme.p.copyWith(
                                  color: Colors.green,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const WidgetSpan(
                                child: Icon(
                                  Icons.check_circle_outline, // Check Icon
                                  size: 20,
                                  color: Colors.green,
                                ),
                                alignment: PlaceholderAlignment.middle,
                              ),
                            ],
                          ),
                        )
                            .animate()
                            .fadeIn(duration: const Duration(milliseconds: 500))
                            .slideY(begin: -0.2, end: 0)),
                  // Display Loading Text if loading and NO error
                  if (loadingText.isNotEmpty && _loadingError.isEmpty)
                    const SizedBox(height: 8),
                  if (loadingText.isNotEmpty && _loadingError.isEmpty)
                    LoadingDotsAnimation(
                      loadingText: loadingText,
                      style: theme.textTheme.p.copyWith(
                        color: Colors.orange,
                        fontWeight: FontWeight.bold,
                      ),
                    ).animate().fadeIn(), // Keep the fade-in animation
                ],
              ),
            ),
            // --- Backend Selection Row ---
            SettingHelp(
              message: 'V2 Vulkan/CPU (Experimental) uses the new native engine for Text-to-Image only. If V2 cannot load, it falls back to Legacy CPU. Img2Img, Inpainting, Outpainting, ControlNet editing and Upscaling still use the legacy engine. Legacy CPU/Vulkan/OpenCL options remain available separately.',
              child: Row(
              children: [
                const Text('Backend:'),
                const SizedBox(width: 8),
                Expanded(
                  child: ShadSelect<String>(
                    placeholder: Text(_selectedBackend),
                    enabled: !(isModelLoading ||
                        isGenerating), // Disable during loading/generation
                    options: _availableBackends
                        .map((backend) => ShadOption(
                              value: backend,
                              child: Text(backend),
                            ))
                        .toList(),
                    selectedOptionBuilder: (context, value) => Text(value),
                    onChanged: (String? newBackend) {
                      if (newBackend != null &&
                          newBackend != _selectedBackend) {
                        // Check if a model is loaded
                        if (_processor != null) {
                          // Show confirmation dialog
                          showShadDialog(
                            context: context,
                            builder: (context) => ShadDialog.alert(
                              title: const Text('Change Backend?'),
                              description: const Text(
                                  'Changing the backend requires unloading the current model and resetting settings. Proceed?'),
                              actions: [
                                ShadButton.outline(
                                  onPressed: () => Navigator.of(context).pop(),
                                  child: const Text('Cancel'),
                                ),
                                ShadButton.destructive(
                                  onPressed: () {
                                    Navigator.of(context).pop(); // Close dialog
                                    print(
                                        "Backend changed with model loaded. Resetting state.");
                                    _resetState(); // Reset state first
                                    print(
                                        "Initializing FFI bindings for: $newBackend");
                                    _applyBackendSelection(newBackend);
                                  },
                                  child: const Text('Confirm Change'),
                                ),
                              ],
                            ),
                          );
                        } else {
                          // No model loaded, just change the backend
                          print("Initializing FFI bindings for: $newBackend");
                          _applyBackendSelection(newBackend);
                        }
                      }
                    },
                  ),
                ),
              ],
            ),
            ),
            const SizedBox(height: 12), // Spacing after backend dropdown
            PixelPerformanceMonitor(
              cpuThreads: _cpuThreads,
              isGenerating: isGenerating,
              stepsPerSecond: _stepsPerSecond,
            ),
            const SizedBox(height: 8),
            // --- Model Loading Row ---
            Row(
              children: [
                ShadButton(
                  enabled: !(isModelLoading || isGenerating),
                  onPressed: showModelLoadDialog,
                  child: const Text('Load Model'),
                ),
                const SizedBox(width: 8),
                if (_ramUsage.isNotEmpty)
                  Text(
                    _ramUsage,
                    style: theme.textTheme.p,
                  ),
                const SizedBox(width: 8),
                /*
                IconButton(
                  icon: const Icon(LucideIcons.circleHelp,
                      size: 24, color: Colors.white),
                  onPressed: () {
                    showShadDialog(
                      context: context,
                      builder: (context) => ShadDialog.alert(
                        title: const Text('Model Information'),
                        constraints: const BoxConstraints(maxWidth: 400),
                        description: const Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Load an SD or Flux model'),
                            SizedBox(height: 8),
                            Text('Supported models:',
                                style: TextStyle(fontWeight: FontWeight.bold)),
                            Text('\nSD 1.x, SD 2.x, SDXL, SDXL Turbo'),
                            Text('SD 3 Medium/Large, SD 3.5 Medium/Large'),
                            Text('Flux 1 Dev, Flux 1 Schnell, Flux Lite'),
                            SizedBox(height: 16),
                            Text('Supported formats:',
                                style: TextStyle(fontWeight: FontWeight.bold)),
                            Text('\nSafeTensors, CKPT, GGUF'),
                            Text('FP32/FP16 and quantized GGUF formats'),
                            Text(
                                'Distilled formats: Turbo, LCM, Lightning, Hyper'),
                            SizedBox(height: 16),
                            Text('Where to download models?',
                                style: TextStyle(fontWeight: FontWeight.bold)),
                            Text('\nRecommended websites:'),
                            Text('• civitai.com'),
                            Text('• huggingface.co'),
                          ],
                        ),
                        actions: [
                          ShadButton(
                            child: const Text('Close'),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                        ],
                      ),
                    );
                  },
                ), */
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                ShadButton(
                  enabled: !(isModelLoading || isGenerating),
                  onPressed: () async {
                    final modelDirPath = await getModelDirectory();
                    final selectedDir = await FilePicker.platform
                        .getDirectoryPath(initialDirectory: modelDirPath);

                    if (selectedDir != null) {
                      final directory = Directory(selectedDir);
                      final files = directory.listSync();
                      final taesdFiles = files
                          .whereType<File>()
                          .where((file) =>
                              file.path.endsWith('.safetensors') ||
                              file.path.endsWith('.bin'))
                          .toList();

                      if (taesdFiles.isNotEmpty) {
                        final selectedTaesd = await showShadDialog<String>(
                          context: context,
                          builder: (BuildContext context) {
                            return ShadDialog.alert(
                              constraints: const BoxConstraints(maxWidth: 400),
                              title: const Text('Select TAESD Model'),
                              description: SizedBox(
                                height: 300,
                                child: Material(
                                  color: Colors.transparent,
                                  child: ShadTable.list(
                                    header: const [
                                      ShadTableCell.header(
                                        child: Text('Model',
                                            style: TextStyle(fontSize: 16)),
                                      ),
                                      ShadTableCell.header(
                                        alignment: Alignment.centerRight,
                                        child: Text('Size',
                                            style: TextStyle(fontSize: 16)),
                                      ),
                                    ],
                                    columnSpanExtent: (index) {
                                      if (index == 0)
                                        return const FixedTableSpanExtent(250);
                                      if (index == 1)
                                        return const FixedTableSpanExtent(80);
                                      return null;
                                    },
                                    children: taesdFiles
                                        .asMap()
                                        .entries
                                        .map(
                                          (entry) => [
                                            ShadTableCell(
                                              child: GestureDetector(
                                                onTap: () => Navigator.pop(
                                                    context, entry.value.path),
                                                child: Padding(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                      vertical: 12.0),
                                                  child: Text(
                                                    entry.value.path
                                                        .split('/')
                                                        .last,
                                                    style: const TextStyle(
                                                      fontWeight:
                                                          FontWeight.w500,
                                                      fontSize: 14,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                            ShadTableCell(
                                              alignment: Alignment.centerRight,
                                              child: GestureDetector(
                                                onTap: () => Navigator.pop(
                                                    context, entry.value.path),
                                                child: Text(
                                                  '${(entry.value.lengthSync() / (1024 * 1024)).toStringAsFixed(1)} MB',
                                                  style: const TextStyle(
                                                      fontSize: 12),
                                                ),
                                              ),
                                            ),
                                          ],
                                        )
                                        .toList(),
                                  ),
                                ),
                              ),
                              actions: [
                                ShadButton.outline(
                                  onPressed: () => Navigator.pop(context),
                                  child: const Text('Cancel'),
                                ),
                              ],
                            );
                          },
                        );

                        if (selectedTaesd != null) {
                          setState(() {
                            _taesdPath = selectedTaesd;
                            loadedComponents['TAESD'] = true;
                            _taesdError = '';

                            // Reinitialize processor if it exists
                            if (_processor != null) {
                              String currentModelPath = _processor!.modelPath;
                              bool currentFlashAttention =
                                  _processor!.useFlashAttention;
                              SDType currentModelType = _processor!.modelType;
                              Schedule currentSchedule = _processor!.schedule;

                              _initializeProcessor(
                                currentModelPath,
                                currentFlashAttention,
                                currentModelType,
                                currentSchedule,
                              );
                            }
                          });
                        }
                      }
                    }
                  },
                  child: const Text('Load TAESD'),
                ),
                const SizedBox(width: 8),
                // Update the TAESD checkbox onChanged handler:
                SettingHelp(
                  message: 'TAESD is a tiny autoencoder used to decode latents faster and with less memory than a full VAE. It can change fine image details; compare results with it on and off for your model.',
                  child: ShadCheckbox(
                  value: useTAESD,
                  onChanged: (isModelLoading || isGenerating)
                      ? null
                      : (bool v) {
                          // Removed check: if (useVAETiling && v) { ... }
                          setState(() {
                            useTAESD = v;
                            if (_processor != null) {
                              String currentModelPath = _processor!.modelPath;
                              bool currentFlashAttention =
                                  _processor!.useFlashAttention;
                              SDType currentModelType = _processor!.modelType;
                              Schedule currentSchedule = _processor!.schedule;

                              _initializeProcessor(
                                currentModelPath,
                                currentFlashAttention,
                                currentModelType,
                                currentSchedule,
                              );
                            }
                          });
                        },
                  label: const Text('Use TAESD'),
                  ),
                ),
              ],
            ),
            if (_taesdError.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 8.0, top: 4.0),
                child: Text(
                  _taesdError,
                  style: theme.textTheme.p.copyWith(
                    color: Colors.red,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ShadAccordion<Map<String, dynamic>>(
              children: [
                ShadAccordionItem<Map<String, dynamic>>(
                  value: const {},
                  title: const Text('Advanced Model Options'), // Renamed title
                  child: Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Column(
                      crossAxisAlignment:
                          CrossAxisAlignment.start, // Align items left
                      children: [
                        // Original content starts here
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            SizedBox(
                              width: 120,
                              child: ShadButton(
                                enabled: !(isModelLoading || isGenerating),
                                onPressed: () async {
                                  final modelDirPath =
                                      await getModelDirectory();
                                  final selectedDir = await FilePicker.platform
                                      .getDirectoryPath(
                                          initialDirectory: modelDirPath);

                                  if (selectedDir != null) {
                                    final directory = Directory(selectedDir);
                                    final files = directory.listSync();
                                    final loraFiles = files
                                        .whereType<File>()
                                        .where((file) =>
                                            file.path
                                                .endsWith('.safetensors') ||
                                            file.path.endsWith('.pt') ||
                                            file.path.endsWith('.ckpt') ||
                                            file.path.endsWith('.bin') ||
                                            file.path.endsWith('.pth'))
                                        .toList();

                                    setState(() {
                                      _loraPath = selectedDir;
                                      loadedComponents['LORA'] = true;
                                      // Store full list of lora names
                                      _loraNames = loraFiles
                                          .map((file) => file.path
                                              .split('/')
                                              .last
                                              .split('.')
                                              .first)
                                          .toList();

                                      if (_processor != null) {
                                        String currentModelPath =
                                            _processor!.modelPath;
                                        bool currentFlashAttention =
                                            _processor!.useFlashAttention;
                                        SDType currentModelType =
                                            _processor!.modelType;
                                        Schedule currentSchedule =
                                            _processor!.schedule;

                                        _initializeProcessor(
                                          currentModelPath,
                                          currentFlashAttention,
                                          currentModelType,
                                          currentSchedule,
                                        );
                                      }
                                    });
                                  }
                                },
                                child: const Text('Load Lora'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                children: _loraNames.map((name) {
                                  // Create a key for each Lora name if it doesn't exist
                                  _loraKeys[name] ??= GlobalKey();

                                  return InkWell(
                                    key: _loraKeys[name],
                                    onTap: () {
                                      final loraTag = "<lora:$name:0.7>";

                                      final RenderBox clickedItem =
                                          _loraKeys[name]!
                                              .currentContext!
                                              .findRenderObject() as RenderBox;
                                      final Offset startPosition = clickedItem
                                          .localToGlobal(Offset.zero);

                                      final RenderBox promptField =
                                          _promptFieldKey.currentContext!
                                              .findRenderObject() as RenderBox;
                                      final Offset targetPosition = promptField
                                          .localToGlobal(Offset.zero);

                                      late final OverlayEntry entry;
                                      entry = OverlayEntry(
                                        builder: (context) => Stack(
                                          children: [
                                            TweenAnimationBuilder<double>(
                                              duration: const Duration(
                                                  milliseconds: 500),
                                              curve: Curves.easeInOut,
                                              tween:
                                                  Tween(begin: 0.0, end: 1.0),
                                              onEnd: () {
                                                setState(() {
                                                  prompt = prompt.isEmpty
                                                      ? loraTag
                                                      : "$prompt $loraTag";
                                                  _promptController.text =
                                                      prompt;
                                                  _promptController.selection =
                                                      TextSelection
                                                          .fromPosition(
                                                    TextPosition(
                                                        offset:
                                                            _promptController
                                                                .text.length),
                                                  );
                                                });
                                                entry.remove();
                                              },
                                              builder: (context, value, child) {
                                                return Positioned(
                                                  left: startPosition.dx,
                                                  top: startPosition.dy +
                                                      (targetPosition.dy -
                                                              startPosition
                                                                  .dy) *
                                                          value,
                                                  child: Opacity(
                                                    opacity: 1 - (value * 0.2),
                                                    child: Material(
                                                      color: Colors.transparent,
                                                      child: Text(
                                                        loraTag,
                                                        style:
                                                            theme.textTheme.p,
                                                      ),
                                                    ),
                                                  ),
                                                );
                                              },
                                            ),
                                          ],
                                        ),
                                      );

                                      Overlay.of(context).insert(entry);
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: theme.colorScheme.primary
                                            .withOpacity(0.1),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        name,
                                        style: theme.textTheme.p.copyWith(
                                          fontSize: 13, // Reduced font size
                                        ),
                                      ),
                                    ),
                                  );
                                }).toList(),
                              ),
                            )
                          ],
                        ),
                        // Added Switch for Diffusion Model Type (Moved)
                        Padding(
                          padding: const EdgeInsets.only(
                              top: 8.0, bottom: 16.0), // Adjusted padding
                          child: SettingHelp(
                          message: 'Use this only when the selected file is a standalone diffusion model rather than a complete checkpoint. Most ordinary one-file checkpoints should leave this off.',
                          child: ShadSwitch(
                            value: _isDiffusionModelType,
                            onChanged: (v) =>
                                setState(() => _isDiffusionModelType = v),
                            label:
                                const Text('Standalone Model'), // Renamed label
                          ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: ShadButton(
                                enabled: !(isModelLoading || isGenerating),
                                onPressed: () async {
                                  final modelDirPath =
                                      await getModelDirectory();
                                  final selectedDir = await FilePicker.platform
                                      .getDirectoryPath(
                                          initialDirectory: modelDirPath);

                                  if (selectedDir != null) {
                                    final directory = Directory(selectedDir);
                                    final files = directory.listSync();
                                    final clipFiles = files
                                        .whereType<File>()
                                        .where((file) =>
                                            file.path
                                                .endsWith('.safetensors') ||
                                            file.path.endsWith('.bin') ||
                                            file.path.endsWith(
                                                '.gguf')) // Added .gguf
                                        .toList();

                                    if (clipFiles.isNotEmpty) {
                                      final selectedClip =
                                          await showShadDialog<String>(
                                        context: context,
                                        builder: (BuildContext context) {
                                          return ShadDialog.alert(
                                            constraints: const BoxConstraints(
                                                maxWidth: 400),
                                            title: const Text('Select Clip_L'),
                                            description: SizedBox(
                                              height: 300,
                                              child: Material(
                                                color: Colors.transparent,
                                                child: ShadTable.list(
                                                  header: const [
                                                    ShadTableCell.header(
                                                      child: Text('Model',
                                                          style: TextStyle(
                                                              fontSize: 16)),
                                                    ),
                                                    ShadTableCell.header(
                                                      alignment:
                                                          Alignment.centerRight,
                                                      child: Text('Size',
                                                          style: TextStyle(
                                                              fontSize: 16)),
                                                    ),
                                                  ],
                                                  columnSpanExtent: (index) {
                                                    if (index == 0) {
                                                      return const FixedTableSpanExtent(
                                                          250);
                                                    }
                                                    if (index == 1) {
                                                      return const FixedTableSpanExtent(
                                                          80);
                                                    }
                                                    return null;
                                                  },
                                                  children: clipFiles
                                                      .asMap()
                                                      .entries
                                                      .map(
                                                        (entry) => [
                                                          ShadTableCell(
                                                            child:
                                                                GestureDetector(
                                                              onTap: () =>
                                                                  Navigator.pop(
                                                                      context,
                                                                      entry
                                                                          .value
                                                                          .path),
                                                              child: Padding(
                                                                padding: const EdgeInsets
                                                                    .symmetric(
                                                                    vertical:
                                                                        12.0),
                                                                child: Text(
                                                                  entry.value
                                                                      .path
                                                                      .split(
                                                                          '/')
                                                                      .last,
                                                                  style:
                                                                      const TextStyle(
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .w500,
                                                                    fontSize:
                                                                        14,
                                                                  ),
                                                                ),
                                                              ),
                                                            ),
                                                          ),
                                                          ShadTableCell(
                                                            alignment: Alignment
                                                                .centerRight,
                                                            child:
                                                                GestureDetector(
                                                              onTap: () =>
                                                                  Navigator.pop(
                                                                      context,
                                                                      entry
                                                                          .value
                                                                          .path),
                                                              child: Text(
                                                                '${(entry.value.lengthSync() / (1024 * 1024)).toStringAsFixed(1)} MB',
                                                                style:
                                                                    const TextStyle(
                                                                        fontSize:
                                                                            12),
                                                              ),
                                                            ),
                                                          ),
                                                        ],
                                                      )
                                                      .toList(),
                                                ),
                                              ),
                                            ),
                                            actions: [
                                              ShadButton.outline(
                                                onPressed: () =>
                                                    Navigator.pop(context),
                                                child: const Text('Cancel'),
                                              ),
                                            ],
                                          );
                                        },
                                      );

                                      if (selectedClip != null) {
                                        setState(() {
                                          _clipLPath = selectedClip;
                                          loadedComponents['Clip_L'] = true;

                                          if (_processor != null) {
                                            String currentModelPath =
                                                _processor!.modelPath;
                                            bool currentFlashAttention =
                                                _processor!.useFlashAttention;
                                            SDType currentModelType =
                                                _processor!.modelType;
                                            Schedule currentSchedule =
                                                _processor!.schedule;

                                            _initializeProcessor(
                                              currentModelPath,
                                              currentFlashAttention,
                                              currentModelType,
                                              currentSchedule,
                                            );
                                          }
                                        });
                                      }
                                    }
                                  }
                                },
                                child: const Text('Load Clip_L'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: ShadButton(
                                enabled: !(isModelLoading || isGenerating),
                                onPressed: () async {
                                  final modelDirPath =
                                      await getModelDirectory();
                                  final selectedDir = await FilePicker.platform
                                      .getDirectoryPath(
                                          initialDirectory: modelDirPath);

                                  if (selectedDir != null) {
                                    final directory = Directory(selectedDir);
                                    final files = directory.listSync();
                                    final clipFiles = files
                                        .whereType<File>()
                                        .where((file) =>
                                            file.path
                                                .endsWith('.safetensors') ||
                                            file.path.endsWith('.bin') ||
                                            file.path.endsWith(
                                                '.gguf')) // Added .gguf
                                        .toList();

                                    if (clipFiles.isNotEmpty) {
                                      final selectedClip =
                                          await showShadDialog<String>(
                                        context: context,
                                        builder: (BuildContext context) {
                                          return ShadDialog.alert(
                                            constraints: const BoxConstraints(
                                                maxWidth: 400),
                                            title: const Text('Select Clip_G'),
                                            description: SizedBox(
                                              height: 300,
                                              child: Material(
                                                color: Colors.transparent,
                                                child: ShadTable.list(
                                                  header: const [
                                                    ShadTableCell.header(
                                                      child: Text('Model',
                                                          style: TextStyle(
                                                              fontSize: 16)),
                                                    ),
                                                    ShadTableCell.header(
                                                      alignment:
                                                          Alignment.centerRight,
                                                      child: Text('Size',
                                                          style: TextStyle(
                                                              fontSize: 16)),
                                                    ),
                                                  ],
                                                  columnSpanExtent: (index) {
                                                    if (index == 0) {
                                                      return const FixedTableSpanExtent(
                                                          250);
                                                    }
                                                    if (index == 1) {
                                                      return const FixedTableSpanExtent(
                                                          80);
                                                    }
                                                    return null;
                                                  },
                                                  children: clipFiles
                                                      .asMap()
                                                      .entries
                                                      .map(
                                                        (entry) => [
                                                          ShadTableCell(
                                                            child:
                                                                GestureDetector(
                                                              onTap: () =>
                                                                  Navigator.pop(
                                                                      context,
                                                                      entry
                                                                          .value
                                                                          .path),
                                                              child: Padding(
                                                                padding: const EdgeInsets
                                                                    .symmetric(
                                                                    vertical:
                                                                        12.0),
                                                                child: Text(
                                                                  entry.value
                                                                      .path
                                                                      .split(
                                                                          '/')
                                                                      .last,
                                                                  style:
                                                                      const TextStyle(
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .w500,
                                                                    fontSize:
                                                                        14,
                                                                  ),
                                                                ),
                                                              ),
                                                            ),
                                                          ),
                                                          ShadTableCell(
                                                            alignment: Alignment
                                                                .centerRight,
                                                            child:
                                                                GestureDetector(
                                                              onTap: () =>
                                                                  Navigator.pop(
                                                                      context,
                                                                      entry
                                                                          .value
                                                                          .path),
                                                              child: Text(
                                                                '${(entry.value.lengthSync() / (1024 * 1024)).toStringAsFixed(1)} MB',
                                                                style:
                                                                    const TextStyle(
                                                                        fontSize:
                                                                            12),
                                                              ),
                                                            ),
                                                          ),
                                                        ],
                                                      )
                                                      .toList(),
                                                ),
                                              ),
                                            ),
                                            actions: [
                                              ShadButton.outline(
                                                onPressed: () =>
                                                    Navigator.pop(context),
                                                child: const Text('Cancel'),
                                              ),
                                            ],
                                          );
                                        },
                                      );

                                      if (selectedClip != null) {
                                        setState(() {
                                          _clipGPath = selectedClip;
                                          loadedComponents['Clip_G'] = true;

                                          if (_processor != null) {
                                            String currentModelPath =
                                                _processor!.modelPath;
                                            bool currentFlashAttention =
                                                _processor!.useFlashAttention;
                                            SDType currentModelType =
                                                _processor!.modelType;
                                            Schedule currentSchedule =
                                                _processor!.schedule;

                                            _initializeProcessor(
                                              currentModelPath,
                                              currentFlashAttention,
                                              currentModelType,
                                              currentSchedule,
                                            );
                                          }
                                        });
                                      }
                                    }
                                  }
                                },
                                child: const Text('Load Clip_G'),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: ShadButton(
                                enabled: !(isModelLoading || isGenerating),
                                onPressed: () async {
                                  final modelDirPath =
                                      await getModelDirectory();
                                  final selectedDir = await FilePicker.platform
                                      .getDirectoryPath(
                                          initialDirectory: modelDirPath);

                                  if (selectedDir != null) {
                                    final directory = Directory(selectedDir);
                                    final files = directory.listSync();
                                    final t5Files = files
                                        .whereType<File>()
                                        .where((file) =>
                                            file.path
                                                .endsWith('.safetensors') ||
                                            file.path.endsWith('.bin') ||
                                            file.path.endsWith(
                                                '.gguf')) // Added .gguf
                                        .toList();

                                    if (t5Files.isNotEmpty) {
                                      final selectedT5 =
                                          await showShadDialog<String>(
                                        context: context,
                                        builder: (BuildContext context) {
                                          return ShadDialog.alert(
                                            constraints: const BoxConstraints(
                                                maxWidth: 400),
                                            title: const Text('Select T5XXL'),
                                            description: SizedBox(
                                              height: 300,
                                              child: Material(
                                                color: Colors.transparent,
                                                child: ShadTable.list(
                                                  header: const [
                                                    ShadTableCell.header(
                                                      child: Text('Model',
                                                          style: TextStyle(
                                                              fontSize: 16)),
                                                    ),
                                                    ShadTableCell.header(
                                                      alignment:
                                                          Alignment.centerRight,
                                                      child: Text('Size',
                                                          style: TextStyle(
                                                              fontSize: 16)),
                                                    ),
                                                  ],
                                                  columnSpanExtent: (index) {
                                                    if (index == 0) {
                                                      return const FixedTableSpanExtent(
                                                          250);
                                                    }
                                                    if (index == 1) {
                                                      return const FixedTableSpanExtent(
                                                          80);
                                                    }
                                                    return null;
                                                  },
                                                  children: t5Files
                                                      .asMap()
                                                      .entries
                                                      .map(
                                                        (entry) => [
                                                          ShadTableCell(
                                                            child:
                                                                GestureDetector(
                                                              onTap: () =>
                                                                  Navigator.pop(
                                                                      context,
                                                                      entry
                                                                          .value
                                                                          .path),
                                                              child: Padding(
                                                                padding: const EdgeInsets
                                                                    .symmetric(
                                                                    vertical:
                                                                        12.0),
                                                                child: Text(
                                                                  entry.value
                                                                      .path
                                                                      .split(
                                                                          '/')
                                                                      .last,
                                                                  style:
                                                                      const TextStyle(
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .w500,
                                                                    fontSize:
                                                                        14,
                                                                  ),
                                                                ),
                                                              ),
                                                            ),
                                                          ),
                                                          ShadTableCell(
                                                            alignment: Alignment
                                                                .centerRight,
                                                            child:
                                                                GestureDetector(
                                                              onTap: () =>
                                                                  Navigator.pop(
                                                                      context,
                                                                      entry
                                                                          .value
                                                                          .path),
                                                              child: Text(
                                                                '${(entry.value.lengthSync() / (1024 * 1024)).toStringAsFixed(1)} MB',
                                                                style:
                                                                    const TextStyle(
                                                                        fontSize:
                                                                            12),
                                                              ),
                                                            ),
                                                          ),
                                                        ],
                                                      )
                                                      .toList(),
                                                ),
                                              ),
                                            ),
                                            actions: [
                                              ShadButton.outline(
                                                onPressed: () =>
                                                    Navigator.pop(context),
                                                child: const Text('Cancel'),
                                              ),
                                            ],
                                          );
                                        },
                                      );

                                      if (selectedT5 != null) {
                                        setState(() {
                                          _t5xxlPath = selectedT5;
                                          loadedComponents['T5XXL'] = true;

                                          if (_processor != null) {
                                            String currentModelPath =
                                                _processor!.modelPath;
                                            bool currentFlashAttention =
                                                _processor!.useFlashAttention;
                                            SDType currentModelType =
                                                _processor!.modelType;
                                            Schedule currentSchedule =
                                                _processor!.schedule;

                                            _initializeProcessor(
                                              currentModelPath,
                                              currentFlashAttention,
                                              currentModelType,
                                              currentSchedule,
                                            );
                                          }
                                        });
                                      }
                                    }
                                  }
                                },
                                child: const Text('Load T5XXL'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: ShadButton(
                                enabled: !(isModelLoading || isGenerating),
                                onPressed: () async {
                                  final modelDirPath =
                                      await getModelDirectory();
                                  final selectedDir = await FilePicker.platform
                                      .getDirectoryPath(
                                          initialDirectory: modelDirPath);

                                  if (selectedDir != null) {
                                    setState(() {
                                      _embedDirPath = selectedDir;
                                      loadedComponents['Embeddings'] = true;

                                      if (_processor != null) {
                                        String currentModelPath =
                                            _processor!.modelPath;
                                        bool currentFlashAttention =
                                            _processor!.useFlashAttention;
                                        SDType currentModelType =
                                            _processor!.modelType;
                                        Schedule currentSchedule =
                                            _processor!.schedule;

                                        _initializeProcessor(
                                          currentModelPath,
                                          currentFlashAttention,
                                          currentModelType,
                                          currentSchedule,
                                        );
                                      }
                                    });
                                  }
                                },
                                child: const Text('Load Embed'),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: ShadButton(
                                enabled: !(isModelLoading || isGenerating),
                                onPressed: () async {
                                  final modelDirPath =
                                      await getModelDirectory();
                                  final selectedDir = await FilePicker.platform
                                      .getDirectoryPath(
                                          initialDirectory: modelDirPath);

                                  if (selectedDir != null) {
                                    final directory = Directory(selectedDir);
                                    final files = directory.listSync();
                                    final vaeFiles = files
                                        .whereType<File>()
                                        .where((file) =>
                                            file.path
                                                .endsWith('.safetensors') ||
                                            file.path.endsWith('.bin'))
                                        .toList();

                                    if (vaeFiles.isNotEmpty) {
                                      final selectedVae =
                                          await showShadDialog<String>(
                                        context: context,
                                        builder: (BuildContext context) {
                                          return ShadDialog.alert(
                                            constraints: const BoxConstraints(
                                                maxWidth: 400),
                                            title: const Text('Select VAE'),
                                            description: SizedBox(
                                              height: 300,
                                              child: Material(
                                                color: Colors.transparent,
                                                child: ShadTable.list(
                                                  header: const [
                                                    ShadTableCell.header(
                                                      child: Text('Model',
                                                          style: TextStyle(
                                                              fontSize: 16)),
                                                    ),
                                                    ShadTableCell.header(
                                                      alignment:
                                                          Alignment.centerRight,
                                                      child: Text('Size',
                                                          style: TextStyle(
                                                              fontSize: 16)),
                                                    ),
                                                  ],
                                                  columnSpanExtent: (index) {
                                                    if (index == 0) {
                                                      return const FixedTableSpanExtent(
                                                          250);
                                                    }
                                                    if (index == 1) {
                                                      return const FixedTableSpanExtent(
                                                          80);
                                                    }
                                                    return null;
                                                  },
                                                  children: vaeFiles
                                                      .asMap()
                                                      .entries
                                                      .map(
                                                        (entry) => [
                                                          ShadTableCell(
                                                            child:
                                                                GestureDetector(
                                                              onTap: () =>
                                                                  Navigator.pop(
                                                                      context,
                                                                      entry
                                                                          .value
                                                                          .path),
                                                              child: Padding(
                                                                padding: const EdgeInsets
                                                                    .symmetric(
                                                                    vertical:
                                                                        12.0),
                                                                child: Text(
                                                                  entry.value
                                                                      .path
                                                                      .split(
                                                                          '/')
                                                                      .last,
                                                                  style:
                                                                      const TextStyle(
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .w500,
                                                                    fontSize:
                                                                        14,
                                                                  ),
                                                                ),
                                                              ),
                                                            ),
                                                          ),
                                                          ShadTableCell(
                                                            alignment: Alignment
                                                                .centerRight,
                                                            child:
                                                                GestureDetector(
                                                              onTap: () =>
                                                                  Navigator.pop(
                                                                      context,
                                                                      entry
                                                                          .value
                                                                          .path),
                                                              child: Text(
                                                                '${(entry.value.lengthSync() / (1024 * 1024)).toStringAsFixed(1)} MB',
                                                                style:
                                                                    const TextStyle(
                                                                        fontSize:
                                                                            12),
                                                              ),
                                                            ),
                                                          ),
                                                        ],
                                                      )
                                                      .toList(),
                                                ),
                                              ),
                                            ),
                                            actions: [
                                              ShadButton.outline(
                                                onPressed: () =>
                                                    Navigator.pop(context),
                                                child: const Text('Cancel'),
                                              ),
                                            ],
                                          );
                                        },
                                      );

                                      if (selectedVae != null) {
                                        setState(() {
                                          _vaePath = selectedVae;
                                          loadedComponents['VAE'] = true;

                                          if (_processor != null) {
                                            String currentModelPath =
                                                _processor!.modelPath;
                                            bool currentFlashAttention =
                                                _processor!.useFlashAttention;
                                            SDType currentModelType =
                                                _processor!.modelType;
                                            Schedule currentSchedule =
                                                _processor!.schedule;

                                            _initializeProcessor(
                                              currentModelPath,
                                              currentFlashAttention,
                                              currentModelType,
                                              currentSchedule,
                                            );
                                          }
                                        });
                                      }
                                    }
                                  }
                                },
                                child: const Text('Load VAE'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            SettingHelp(
                              message: 'Enable the separately loaded VAE when you want to use that decoder instead of the model default. Only enable this after loading a compatible VAE for the checkpoint.',
                              child: ShadCheckbox(
                                value: useVAE,
                              onChanged: (isModelLoading || isGenerating)
                                  ? null
                                  : (bool v) {
                                      if (_vaePath == null) {
                                        _showTemporaryError(
                                            'Please load VAE model first');
                                        return;
                                      }
                                      setState(() {
                                        useVAE = v;
                                        if (_processor != null) {
                                          String currentModelPath =
                                              _processor!.modelPath;
                                          bool currentFlashAttention =
                                              _processor!.useFlashAttention;
                                          SDType currentModelType =
                                              _processor!.modelType;
                                          Schedule currentSchedule =
                                              _processor!.schedule;

                                          _initializeProcessor(
                                            currentModelPath,
                                            currentFlashAttention,
                                            currentModelType,
                                            currentSchedule,
                                          );
                                        }
                                      });
                                    },
                              label: const Text('Use VAE'),
                              ),
                            ),
                          ],
                        ),
                        // VAE Tiling checkbox moved to the new accordion below
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            SettingHelp(
              message: 'Describe what you want the model to create. Put the main subject, appearance, action, environment, lighting and camera/style details here. Clear, specific phrases usually work better than contradictory instructions.',
              child: ShadInput(
                key: _promptFieldKey,
                placeholder: const Text('Prompt'),
                controller: _promptController,
                onChanged: (String? v) => setState(() => prompt = v ?? ''),
              ),
            ),
            const SizedBox(height: 16),
            SettingHelp(
              message: 'Describe things you want the model to avoid, such as unwanted objects, visual defects or styles. Negative prompts are model-dependent and may have little effect on some distilled checkpoints.',
              child: ShadInput(
                placeholder: const Text('Negative Prompt'),
                controller: _negativePromptController,
                onChanged: (String? v) =>
                    setState(() => negativePrompt = v ?? ''),
              ),
            ),
            const SizedBox(height: 8),
            PromptToolsButton(
              promptController: _promptController,
              negativePromptController: _negativePromptController,
              onPromptChanged: (value) => setState(() => prompt = value),
              onNegativePromptChanged: (value) =>
                  setState(() => negativePrompt = value),
            ),
            const SizedBox(height: 16),

            // --- New Advanced Sampling Options Accordion ---
            ShadAccordion<Map<String, dynamic>>(
              children: [
                ShadAccordionItem<Map<String, dynamic>>(
                  value: const {}, // Unique value for this item
                  title: const Text('Advanced Sampling Options'),
                  child: Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Moved VAE Tiling Checkbox
                        SettingHelp(
                          message: 'VAE tiling decodes the image in smaller tiles to reduce peak memory use. This is useful on phones and for larger images, but can add processing overhead and sometimes visible tile differences.',
                          child: ShadCheckbox(
                            value: useVAETiling,
                          onChanged: (isModelLoading || isGenerating)
                              ? null
                              : (bool v) {
                                  // Removed check: if (useTAESD && v) { ... }
                                  setState(() {
                                    useVAETiling = v;
                                    // Reinitialize processor if needed (already handled in original code)
                                    if (_processor != null) {
                                      String currentModelPath =
                                          _processor!.modelPath;
                                      bool currentFlashAttention =
                                          _processor!.useFlashAttention;
                                      SDType currentModelType =
                                          _processor!.modelType;
                                      Schedule currentSchedule =
                                          _processor!.schedule;
                                      _initializeProcessor(
                                        currentModelPath,
                                        currentFlashAttention,
                                        currentModelType,
                                        currentSchedule,
                                      );
                                    }
                                  });
                                },
                          label: const Text('VAE Tiling'),
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Clip Skip Slider
                        SettingHelp(
                          message: 'Clip Skip changes how many final text-encoder layers are skipped. It can affect prompt interpretation on some SD 1.x models. Keep the default unless your model recommends another value.',
                          child: Row(
                            children: [
                              const Text('Clip Skip'),
                              const SizedBox(width: 8),
                              Expanded(child: ShadSlider(
                                initialValue: clipSkip,
                                min: 0,
                                max: 2,
                                divisions: 2,
                                onChanged: (v) => setState(() => clipSkip = v),
                              )),
                              Text(clipSkip.toInt().toString()),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Eta Slider
                        SettingHelp(
                          message: 'Eta controls additional stochasticity for samplers that use it. Some sampling methods ignore this value. Leave it at 0 unless you know your sampler uses Eta.',
                          child: Row(
                            children: [
                              const Text('Eta'),
                              const SizedBox(width: 8),
                              Expanded(child: ShadSlider(
                                initialValue: eta,
                                min: 0.0,
                                max: 1.0,
                                divisions: 20,
                                onChanged: (v) => setState(() => eta = v),
                              )),
                              Text(eta.toStringAsFixed(2)),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Guidance Slider
                        SettingHelp(
                          message: 'Guidance (CFG) controls how strongly the prompt conditions generation. Higher values push harder toward the prompt, but can also cause harsh colours or unnatural results. The useful range depends on the model and sampler.',
                          child: Row(
                            children: [
                              const Text('Guidance'),
                              const SizedBox(width: 8),
                              Expanded(child: ShadSlider(
                                initialValue: guidance,
                                min: 0.0,
                                max: 40.0,
                                divisions: 800,
                                onChanged: (v) => setState(() => guidance = v),
                              )),
                              Text(guidance.toStringAsFixed(2)),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        // SLG Scale Slider
                        SettingHelp(
                          message: 'Skip Layer Guidance adjusts selected transformer layers during sampling. It is architecture-dependent; many SD 1.5 and SDXL checkpoints do not need it. Keep 0 unless your model guidance recommends SLG.',
                          child: Row(
                            children: [
                              const Text('SLG Scale'),
                              const SizedBox(width: 8),
                              Expanded(child: ShadSlider(
                                initialValue: slgScale,
                                min: 0.0,
                                max: 7.0,
                                divisions: 140,
                                onChanged: (v) => setState(() => slgScale = v),
                              )),
                              Text(slgScale.toStringAsFixed(2)),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Skip Layers Text Field
                        SettingHelp(
                          message: 'Optional comma-separated layer indexes used by Skip Layer Guidance. This only has an effect when the architecture supports SLG and SLG Scale is enabled. Leave empty for normal sampling.',
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ShadInput(
                                controller: _skipLayersController,
                                placeholder: const Text('Skip Layers (e.g., 7,8,9)'),
                                keyboardType: TextInputType.text,
                                onChanged: (String? v) {
                                  final text = v ?? '';
                                  final regex = RegExp(r'^(?:\d+(?:,\s*\d+)*)?$');
                                  if (text.isEmpty || regex.hasMatch(text)) {
                                    setState(() {
                                      skipLayersText = text;
                                      _skipLayersErrorText = null;
                                    });
                                  } else {
                                    setState(() {
                                      _skipLayersErrorText =
                                          'Invalid format (use numbers separated by commas)';
                                    });
                                  }
                                },
                              ),
                              if (_skipLayersErrorText != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4.0, left: 2.0),
                                  child: Text(
                                    _skipLayersErrorText!,
                                    style: theme.textTheme.p.copyWith(
                                      color: Colors.red,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Skip Layer Start Slider
                        SettingHelp(
                          message: 'The fraction of the sampling process at which Skip Layer Guidance begins. It matters only when SLG is active.',
                          child: Row(
                            children: [
                              const Text('Skip Layer Start'),
                              const SizedBox(width: 8),
                              Expanded(child: ShadSlider(
                                initialValue: skipLayerStart,
                                min: 0.0,
                                max: 1.0,
                                divisions: 100,
                                onChanged: (v) {
                                  if (v < skipLayerEnd) {
                                    setState(() => skipLayerStart = v);
                                  }
                                },
                              )),
                              Text(skipLayerStart.toStringAsFixed(2)),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Skip Layer End Slider
                        SettingHelp(
                          message: 'The fraction of the sampling process at which Skip Layer Guidance stops. It must remain greater than Skip Layer Start.',
                          child: Row(
                            children: [
                              const Text('Skip Layer End'),
                              const SizedBox(width: 8),
                              Expanded(child: ShadSlider(
                                initialValue: skipLayerEnd,
                                min: 0.0,
                                max: 1.0,
                                divisions: 100,
                                onChanged: (v) {
                                  if (v > skipLayerStart) {
                                    setState(() => skipLayerEnd = v);
                                  }
                                },
                              )),
                              Text(skipLayerEnd.toStringAsFixed(2)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            // --- End New Accordion ---

            const SizedBox(height: 16),
            const SizedBox(height: 16),
            SettingHelp(
              message: 'ControlNet adds guidance from a reference image, such as edges or pose structure. It requires a compatible ControlNet model to be loaded. Enabling the switch alone does not load a model.',
              child: Row(
                children: [
                  const Text('Use ControlNet'),
                  const SizedBox(width: 8),
                  ShadSwitch(
                    value: useControlNet,
                    onChanged: (isModelLoading || isGenerating)
                        ? null
                        : (bool v) {
                            setState(() {
                              useControlNet = v;
                              if (_processor != null) {
                                String currentModelPath = _processor!.modelPath;
                                bool currentFlashAttention = _processor!.useFlashAttention;
                                SDType currentModelType = _processor!.modelType;
                                Schedule currentSchedule = _processor!.schedule;
                                if (v) {
                                  if (_controlNetPath != null) {
                                    _initializeProcessor(currentModelPath,
                                        currentFlashAttention, currentModelType, currentSchedule);
                                  }
                                } else if (_controlNetPath != null) {
                                  _controlNetPath = null;
                                  _initializeProcessor(currentModelPath,
                                      currentFlashAttention, currentModelType, currentSchedule);
                                  loadedComponents.remove('ControlNet');
                                } else {
                                  loadedComponents.remove('ControlNet');
                                }
                              }
                            });
                          },
                  ),
                ],
              ),
            ),
            if (useControlNet) ...[
              const SizedBox(height: 16),
              ShadAccordion<Map<String, dynamic>>(
                children: [
                  // Replace the ControlNet options section with this improved version
                  ShadAccordionItem<Map<String, dynamic>>(
                    value: const {},
                    title: const Text('ControlNet Options'),
                    child: Padding(
                      padding: const EdgeInsets.all(8.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment
                            .start, // Align children to the left
                        children: [
                          Row(
                            children: [
                              Expanded(
                                // Made the button expand to full width to prevent overflow
                                child: ShadButton(
                                  enabled: !(isModelLoading || isGenerating),
                                  onPressed: () async {
                                    final modelDirPath =
                                        await getModelDirectory();
                                    final selectedDir = await FilePicker
                                        .platform
                                        .getDirectoryPath(
                                            initialDirectory: modelDirPath);

                                    if (selectedDir != null) {
                                      final directory = Directory(selectedDir);
                                      final files = directory.listSync();
                                      final controlNetFiles = files
                                          .whereType<File>()
                                          .where((file) =>
                                              file.path
                                                  .endsWith('.safetensors') ||
                                              file.path.endsWith('.bin') ||
                                              file.path.endsWith('.pth') ||
                                              file.path.endsWith('.ckpt'))
                                          .toList();

                                      if (controlNetFiles.isNotEmpty) {
                                        final selectedControlNet =
                                            await showShadDialog<String>(
                                          context: context,
                                          builder: (BuildContext context) {
                                            return ShadDialog.alert(
                                              constraints: const BoxConstraints(
                                                  maxWidth: 400),
                                              title: const Text(
                                                  'Select ControlNet Model'),
                                              description: SizedBox(
                                                height: 300,
                                                child: Material(
                                                  color: Colors.transparent,
                                                  child: ShadTable.list(
                                                    header: const [
                                                      ShadTableCell.header(
                                                          child: Text('Model',
                                                              style: TextStyle(
                                                                  fontSize:
                                                                      16))),
                                                      ShadTableCell.header(
                                                          alignment: Alignment
                                                              .centerRight,
                                                          child: Text('Size',
                                                              style: TextStyle(
                                                                  fontSize:
                                                                      16))),
                                                    ],
                                                    columnSpanExtent: (index) {
                                                      if (index == 0)
                                                        return const FixedTableSpanExtent(
                                                            250);
                                                      if (index == 1)
                                                        return const FixedTableSpanExtent(
                                                            80);
                                                      return null;
                                                    },
                                                    children: controlNetFiles
                                                        .asMap()
                                                        .entries
                                                        .map((entry) => [
                                                              ShadTableCell(
                                                                child:
                                                                    GestureDetector(
                                                                  onTap: () => Navigator.pop(
                                                                      context,
                                                                      entry
                                                                          .value
                                                                          .path),
                                                                  child:
                                                                      Padding(
                                                                    padding: const EdgeInsets
                                                                        .symmetric(
                                                                        vertical:
                                                                            12.0),
                                                                    child: Text(
                                                                      entry
                                                                          .value
                                                                          .path
                                                                          .split(
                                                                              '/')
                                                                          .last,
                                                                      style: const TextStyle(
                                                                          fontWeight: FontWeight
                                                                              .w500,
                                                                          fontSize:
                                                                              14),
                                                                    ),
                                                                  ),
                                                                ),
                                                              ),
                                                              ShadTableCell(
                                                                alignment: Alignment
                                                                    .centerRight,
                                                                child:
                                                                    GestureDetector(
                                                                  onTap: () => Navigator.pop(
                                                                      context,
                                                                      entry
                                                                          .value
                                                                          .path),
                                                                  child: Text(
                                                                    '${(entry.value.lengthSync() / (1024 * 1024)).toStringAsFixed(1)} MB',
                                                                    style: const TextStyle(
                                                                        fontSize:
                                                                            12),
                                                                  ),
                                                                ),
                                                              ),
                                                            ])
                                                        .toList(),
                                                  ),
                                                ),
                                              ),
                                              actions: [
                                                ShadButton.outline(
                                                  onPressed: () =>
                                                      Navigator.pop(context),
                                                  child: const Text('Cancel'),
                                                ),
                                              ],
                                            );
                                          },
                                        );

                                        if (selectedControlNet != null) {
                                          setState(() {
                                            _controlNetPath =
                                                selectedControlNet;
                                            loadedComponents['ControlNet'] =
                                                true;
                                            if (_processor != null) {
                                              String currentModelPath =
                                                  _processor!.modelPath;
                                              bool currentFlashAttention =
                                                  _processor!.useFlashAttention;
                                              SDType currentModelType =
                                                  _processor!.modelType;
                                              Schedule currentSchedule =
                                                  _processor!.schedule;
                                              _initializeProcessor(
                                                currentModelPath,
                                                currentFlashAttention,
                                                currentModelType,
                                                currentSchedule,
                                              );
                                            }
                                          });
                                        }
                                      }
                                    }
                                  },
                                  child: const Text('Load ControlNet'),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          // Removed "Use Image Reference" checkbox
                          // Always show image input and Canny options when ControlNet is enabled
                          ...[
                            const SizedBox(height: 16),
                            GestureDetector(
                              onTap: (isModelLoading || isGenerating)
                                  ? null
                                  : () async {
                                      final picker = ImagePicker();
                                      final pickedFile = await picker.pickImage(
                                          source: ImageSource.gallery);

                                      if (pickedFile != null) {
                                        final bytes =
                                            await pickedFile.readAsBytes();
                                        final decodedImage =
                                            img.decodeImage(bytes);

                                        if (decodedImage == null) {
                                          _showTemporaryError(
                                              'Failed to decode image');
                                          return;
                                        }

                                        final rgbBytes = Uint8List(
                                            decodedImage.width *
                                                decodedImage.height *
                                                3);
                                        int rgbIndex = 0;

                                        for (int y = 0;
                                            y < decodedImage.height;
                                            y++) {
                                          for (int x = 0;
                                              x < decodedImage.width;
                                              x++) {
                                            final pixel =
                                                decodedImage.getPixel(x, y);
                                            rgbBytes[rgbIndex] =
                                                pixel.r.toInt();
                                            rgbBytes[rgbIndex + 1] =
                                                pixel.g.toInt();
                                            rgbBytes[rgbIndex + 2] =
                                                pixel.b.toInt();
                                            rgbIndex += 3;
                                          }
                                        }

                                        setState(() {
                                          _controlImage = File(pickedFile.path);
                                          _controlRgbBytes = rgbBytes;
                                          _controlWidth = decodedImage.width;
                                          _controlHeight = decodedImage.height;
                                        });
                                      }
                                    },
                              child: DottedBorder(
                                borderType: BorderType.RRect,
                                radius: const Radius.circular(8),
                                color:
                                    theme.colorScheme.primary.withOpacity(0.5),
                                strokeWidth: 2,
                                dashPattern: const [8, 4],
                                child: Container(
                                  height: 200,
                                  width: double.infinity,
                                  child: Center(
                                    child: _controlImage == null
                                        ? Column(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              Icon(
                                                Icons.add_photo_alternate,
                                                size: 64,
                                                color: theme.colorScheme.primary
                                                    .withOpacity(0.5),
                                              ),
                                              const SizedBox(height: 12),
                                              Text(
                                                'Load control image',
                                                style: TextStyle(
                                                    color: theme
                                                        .colorScheme.primary
                                                        .withOpacity(0.5),
                                                    fontSize: 16),
                                              ),
                                            ],
                                          )
                                        : Image.file(_controlImage!,
                                            fit: BoxFit.contain),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 16),
                            // Dropdown for Crop/Resize
                            SettingHelp(
                              message: 'Choose how the reference image is fitted to the generation dimensions. Resize fits the full image but may change proportions; Crop keeps proportions but may cut off edges.',
                              child: Row(
                              children: [
                                const Text('Reference Handling:'),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: ShadSelect<String>(
                                    placeholder:
                                        Text(_controlImageProcessingMode),
                                    options: const [
                                      ShadOption(
                                          value: 'Resize',
                                          child: Text('Resize')),
                                      ShadOption(
                                          value: 'Crop', child: Text('Crop')),
                                    ],
                                    selectedOptionBuilder: (context, value) =>
                                        Text(value),
                                    onChanged: (String? value) {
                                      if (value != null) {
                                        setState(() =>
                                            _controlImageProcessingMode =
                                                value);
                                      }
                                    },
                                  ),
                                ),
                              ],
                            ),
                            ),
                            const SizedBox(height: 16),
                            // Left-aligned checkbox for "Use Canny"
                            SettingHelp(
                              message: 'Canny detects strong edges in the reference image and sends the resulting outline to ControlNet. It helps preserve contours and layout, but requires a compatible edge/Canny ControlNet model.',
                              child: Align(
                              alignment: Alignment.centerLeft,
                              child: Row(
                                children: [
                                  ShadCheckbox(
                                    value: useCanny,
                                    onChanged: (_controlImage == null ||
                                            isModelLoading ||
                                            isGenerating ||
                                            isCannyProcessing)
                                        ? null
                                        : (bool v) {
                                            setState(() {
                                              useCanny = v;
                                              if (v && _controlImage != null) {
                                                // Process the image with Canny
                                                _processCannyImage();
                                              }
                                            });
                                          },
                                    label: const Text('Use Canny'),
                                  ),
                                  if (isCannyProcessing)
                                    Padding(
                                      padding: const EdgeInsets.only(left: 8.0),
                                      child: SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: theme.colorScheme.primary,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            ),
                            if (useCanny && _cannyImage != null) ...[
                              const SizedBox(height: 16),
                              const Text('Canny Edge Detection Result',
                                  style:
                                      TextStyle(fontWeight: FontWeight.bold)),
                              const SizedBox(height: 8),
                              Container(
                                decoration: BoxDecoration(
                                  border: Border.all(
                                      color: theme.colorScheme.primary
                                          .withOpacity(0.5)),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                height: 200,
                                width: double.infinity,
                                child: Center(
                                  child: _cannyImage!,
                                ),
                              ),
                            ],
                          ], // End of always shown block
                          const SizedBox(height: 16),
                          SettingHelp(
                            message: 'Controls how strongly ControlNet follows the reference or edge map. Lower values give the text prompt more freedom; higher values preserve the reference structure more strongly.',
                            child: Row(
                              children: [
                                const Text('Control Strength'),
                              const SizedBox(width: 8),
                              Expanded(
                                child: ShadSlider(
                                  initialValue: controlStrength,
                                  min: 0.0,
                                  max: 1.0,
                                  divisions: 20,
                                  onChanged: (v) =>
                                      setState(() => controlStrength = v),
                                ),
                              ),
                              Text(controlStrength.toStringAsFixed(2)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 16), // Added spacing
            SettingHelp(
              message: 'The sampler determines how the model removes noise at each step. Different samplers trade speed, smoothness and detail differently. Start with a model-recommended sampler; Euler a is a common SD 1.5 choice.',
              child: Row(
                children: [
                  const Text('Sampling Method'),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ShadSelect<String>(
                      placeholder: const Text('euler_a'),
                      options: samplingMethods
                          .map((method) => ShadOption(
                                value: method,
                                child: Text(method),
                              ))
                          .toList(),
                      selectedOptionBuilder: (context, value) => Text(value),
                      onChanged: (String? value) =>
                          setState(() => samplingMethod = value ?? 'euler_a'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SettingHelp(
              message: 'CFG scale controls prompt adherence. Higher CFG generally pushes harder toward the text prompt, but too much can reduce naturalness or create artifacts. LCM, Turbo and Lightning models often need much lower CFG than ordinary checkpoints.',
              child: Row(
                children: [
                  const Text('CFG'),
                  const SizedBox(width: 8),
                  Expanded(child: ShadSlider(
                    initialValue: cfg,
                    min: 1,
                    max: 20,
                    divisions: 38,
                    onChanged: (v) => setState(() => cfg = v),
                  )),
                  Text(cfg.toStringAsFixed(1)),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SettingHelp(
              message: 'The number of denoising iterations. More steps can improve convergence or detail up to a point, but take longer. LCM, Turbo and Lightning models are designed for fewer steps than ordinary checkpoints.',
              child: Row(
                children: [
                  const Text('Steps'),
                  const SizedBox(width: 8),
                  Expanded(child: ShadSlider(
                    initialValue: steps.toDouble(),
                    min: 1,
                    max: 50,
                    divisions: 49,
                    onChanged: (v) => setState(() => steps = v.toInt()),
                  )),
                  Text(steps.toString()),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SettingHelp(
              message: 'Width sets the horizontal pixel count of the generated image. Larger dimensions consume substantially more memory and can slow down or crash generation on a phone.',
              child: Row(
                children: [
                  const Text('Width'),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ShadSelect<int>(
                      maxHeight: 200,
                      placeholder: const Text('512'),
                      options: getWidthOptions()
                          .map((w) => ShadOption(value: w, child: Text(w.toString())))
                          .toList(),
                      selectedOptionBuilder: (context, value) => Text(value.toString()),
                      onChanged: (int? value) {
                        if (value != null) setState(() => width = value);
                      },
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            SettingHelp(
              message: 'Height sets the vertical pixel count. Width × height determines the canvas size; raising both dimensions increases memory use quickly. Start small on the Pixel and increase gradually.',
              child: Row(
                children: [
                  const Text('Height'),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ShadSelect<int>(
                      maxHeight: 200,
                      placeholder: const Text('512'),
                      options: getHeightOptions()
                          .map((h) => ShadOption(value: h, child: Text(h.toString())))
                          .toList(),
                      selectedOptionBuilder: (context, value) => Text(value.toString()),
                      onChanged: (int? value) {
                        if (value != null) setState(() => height = value);
                      },
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SettingHelp(
              message: 'The seed initializes the random noise. A fixed seed helps reproduce a similar result when the model, prompt, sampler, steps and other settings are unchanged. Use -1 for a new random seed.',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Seed (-1 for random)'),
                  const SizedBox(height: 8),
                  ShadInput(
                    placeholder: const Text('Seed'),
                    keyboardType: TextInputType.number,
                    onChanged: (String? v) => setState(() => seed = v ?? "-1"),
                    initialValue: seed,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SettingHelp(
              message: 'Generate 1–4 image variants sequentially using the same loaded model. Each image is saved separately. This does not make one image faster; it avoids manually restarting each variation. A fixed seed increments by one per image, while -1 requests a fresh random seed for every image.',
              child: Row(
                children: [
                  const Text('Variants per run'),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ShadSelect<int>(
                      placeholder: Text(_batchCount.toString()),
                      enabled: !(isModelLoading || isGenerating),
                      options: [1, 2, 3, 4]
                          .map(
                            (count) => ShadOption(
                              value: count,
                              child: Text(count == 1 ? '1 image' : '$count images'),
                            ),
                          )
                          .toList(),
                      selectedOptionBuilder: (context, value) =>
                          Text(value.toString()),
                      onChanged: (value) {
                        if (value != null) {
                          setState(() => _batchCount = value);
                        }
                      },
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            ShadAccordion<Map<String, dynamic>>(
              children: [
                ShadAccordionItem<Map<String, dynamic>>(
                  value: const {'generation-presets': true},
                  title: const Text('Saved Generation Presets'),
                  child: Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Save sampler, guidance, steps, dimensions and advanced sampling values. Prompts and negative prompts are not stored. Presets remember the model filename they were saved with, but never switch models automatically.',
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            ShadButton.outline(
                              enabled: !(isModelLoading || isGenerating),
                              onPressed: _saveGenerationPreset,
                              child: const Text('Save current settings'),
                            ),
                            ShadButton(
                              enabled: !(isModelLoading || isGenerating),
                              onPressed: _loadGenerationPreset,
                              child: const Text('Load a preset'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              // Wrap buttons in a Row
              children: [
                ShadButton(
                  enabled: !(isModelLoading || isGenerating),
                  onPressed: () async {
                    if (_processor == null) {
                      // Show error if no model is loaded
                      _handleLoadingError(
                          'modelError', 'Please load a model first.');
                      // Scroll to top to show the error
                      _scrollController.animateTo(
                        0.0,
                        duration: const Duration(milliseconds: 500),
                        curve: Curves.easeInOut,
                      );
                      return;
                    }
                    // Clear any previous loading errors before generating
                    if (_loadingError.isNotEmpty) {
                      setState(() {
                        _loadingError = '';
                        _loadingErrorType = '';
                        _loadingErrorTimer?.cancel();
                      });
                    }
                    final previousLivePreview = _livePreviewImage;
                    setState(() {
                      isGenerating = true;
                      _livePreviewImage = null;
                      _livePreviewStep = null;
                      _livePreviewStatus = _selectedBackend.startsWith('V2 ')
                          ? 'Waiting for the first V2 preview frame…'
                          : 'Live preview requires the experimental V2 backend.';
                      // _modelError = ''; // Replaced by _loadingError logic
                      status = 'Generating image...';
                      progress = 0;
                      _generationLogs = []; // Clear previous logs
                      _showLogsButton =
                          false; // Hide log button until generation finishes
                    });
                    if (previousLivePreview != null) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        previousLivePreview.dispose();
                      });
                    }

                    // --- Control Image Processing Logic (Existing) ---
                    Uint8List? finalControlBytes = _controlRgbBytes;
                    int? finalControlWidth = _controlWidth;
                    int? finalControlHeight = _controlHeight;
                    Uint8List? sourceBytes;
                    int? sourceWidth;
                    int? sourceHeight;
                    if (useControlNet) {
                      // Removed check for useControlImage
                      if (useCanny && _cannyProcessor?.resultRgbBytes != null) {
                        sourceBytes = _cannyProcessor!.resultRgbBytes!;
                        sourceWidth = _cannyProcessor!.resultWidth!;
                        sourceHeight = _cannyProcessor!.resultHeight!;
                        sourceBytes = _ensureRgbFormat(
                            sourceBytes, sourceWidth, sourceHeight);
                      } else if (_controlRgbBytes != null) {
                        sourceBytes = _controlRgbBytes;
                        sourceWidth = _controlWidth;
                        sourceHeight = _controlHeight;
                        if (sourceBytes != null &&
                            sourceWidth != null &&
                            sourceHeight != null) {
                          sourceBytes = _ensureRgbFormat(
                              sourceBytes, sourceWidth, sourceHeight);
                        }
                      }
                    }
                    if (sourceBytes != null &&
                        sourceWidth != null &&
                        sourceHeight != null) {
                      if (sourceWidth != width || sourceHeight != height) {
                        try {
                          print(
                              'Control image dimensions ($sourceWidth x $sourceHeight) differ from target ($width x $height). Processing using $_controlImageProcessingMode...');
                          ProcessedImageData processedData;
                          if (_controlImageProcessingMode == 'Crop') {
                            processedData = cropImage(sourceBytes, sourceWidth,
                                sourceHeight, width, height);
                          } else {
                            processedData = resizeImage(sourceBytes,
                                sourceWidth, sourceHeight, width, height);
                          }
                          finalControlBytes = processedData.bytes;
                          finalControlWidth = processedData.width;
                          finalControlHeight = processedData.height;
                          print(
                              'Control image processed to $finalControlWidth x $finalControlHeight.');
                        } catch (e) {
                          print("Error processing control image: $e");
                          _showTemporaryError(
                              'Error processing control image: $e');
                          setState(() => isGenerating = false);
                          return;
                        }
                      } else {
                        finalControlBytes = sourceBytes;
                        finalControlWidth = sourceWidth;
                        finalControlHeight = sourceHeight;
                      }
                    } else {
                      finalControlBytes = null;
                      finalControlWidth = null;
                      finalControlHeight = null;
                    }
                    // --- End Control Image Processing Logic ---

                    // --- Skip Layers Formatting ---
                    String? formattedSkipLayers;
                    if (_skipLayersErrorText == null &&
                        skipLayersText.trim().isNotEmpty) {
                      // Remove whitespace and format as "[num1,num2,...]"
                      final numbers = skipLayersText
                          .split(',')
                          .map((s) => s.trim())
                          .where((s) => s.isNotEmpty)
                          .toList();
                      if (numbers.isNotEmpty) {
                        formattedSkipLayers = '[${numbers.join(',')}]';
                      }
                    }
                    // --- End Skip Layers Formatting ---

                    final sampleMethodIndex = SampleMethod.values
                        .firstWhere(
                          (method) =>
                              method.displayName.toLowerCase() ==
                              samplingMethod.toLowerCase(),
                          orElse: () => SampleMethod.EULER_A,
                        )
                        .index;

                    _batchRequest = {
                      'prompt': prompt,
                      'negativePrompt': negativePrompt,
                      'cfgScale': cfg,
                      'sampleSteps': steps,
                      'width': width,
                      'height': height,
                      'seed': int.tryParse(seed) ?? -1,
                      'sampleMethod': sampleMethodIndex,
                      'clipSkip': clipSkip.toInt(),
                      'eta': eta,
                      'guidance': guidance,
                      'slgScale': slgScale,
                      'skipLayersText': formattedSkipLayers,
                      'skipLayerStart': skipLayerStart,
                      'skipLayerEnd': skipLayerEnd,
                      'controlImageData': finalControlBytes,
                      'controlImageWidth': finalControlWidth,
                      'controlImageHeight': finalControlHeight,
                      'controlStrength': controlStrength,
                    };
                    _batchTotal = _batchCount;
                    _batchIndex = 0;
                    _batchRemaining = _batchCount - 1;
                    await _runNextBatchImage();
                  },
                  child: const Text('Generate'),
                ),
                const SizedBox(width: 8), // Add spacing between buttons
                if (_showLogsButton &&
                    _generationLogs
                        .isNotEmpty) // Conditionally show the log button only if logs exist
                  ShadButton.outline(
                    onPressed: _showLogsDialog,
                    child: const Text('Show Logs'),
                  ),
              ],
            ),
            // Removed the old _modelError display, it's handled above
            const SizedBox(height: 16),
            LinearProgressIndicator(
              value: progress,
              backgroundColor: theme.colorScheme.background,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 8),
            Text(status, style: theme.textTheme.p),
            if (isGenerating &&
                PixelEditionPreferences.instance.liveSamplingPreview)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Live sampling preview',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                          Text(
                            _livePreviewStep == null
                                ? 'Waiting'
                                : 'Step ${_livePreviewStep}/$steps',
                            style: theme.textTheme.muted,
                          ),
                          IconButton(
                            tooltip: _isLivePreviewVisible
                                ? 'Hide live preview'
                                : 'Show live preview',
                            onPressed: () => setState(() {
                              _isLivePreviewVisible = !_isLivePreviewVisible;
                            }),
                            icon: Icon(
                              _isLivePreviewVisible
                                  ? Icons.visibility_off
                                  : Icons.visibility,
                            ),
                          ),
                        ],
                      ),
                      if (_isLivePreviewVisible && _livePreviewImage != null)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 360),
                            child: SizedBox(
                              width: double.infinity,
                              child: RawImage(
                                image: _livePreviewImage,
                                fit: BoxFit.contain,
                                filterQuality: FilterQuality.low,
                              ),
                            ),
                          ),
                        ),
                      if (_isLivePreviewVisible && _livePreviewImage == null)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 20),
                          child: Center(
                            child: Text(
                              _livePreviewStatus,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.muted,
                            ),
                          ),
                        ),
                      const Text(
                        'Fast latent projection. The finished image may look different.',
                        style: TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),
            if (_generatedImage != null)
              GeneratedPreviewPanel(
                image: _generatedImage!,
                visible: _isGeneratedImageVisible,
                onVisibilityChanged: (visible) =>
                    setState(() => _isGeneratedImageVisible = visible),
              ),
          ],
        ),
      ),
    );
  }

  // Method to show the logs dialog
  void _showLogsDialog() {
    showShadDialog(
      context: context,
      builder: (context) => ShadDialog.alert(
        constraints:
            const BoxConstraints(maxWidth: 600, maxHeight: 500), // Adjust size
        title: const Text('Generation Logs'),
        description: SizedBox(
          // Constrain the height of the scrollable area
          height: 300, // Adjust height as needed
          child: SingleChildScrollView(
            child: Padding(
              padding:
                  const EdgeInsets.symmetric(vertical: 8.0, horizontal: 4.0),
              child: SelectableText(
                _generationLogs.join('\n'), // Join logs with newlines
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ),
          ),
        ),
        actions: [
          ShadButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}
