import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import 'ffi_bindings.dart';
import 'pixel_cpu_topology.dart';

/// Persistent Pixel Edition appearance and inference preferences.
///
/// This class only changes app-level settings. It never changes CPU governors,
/// voltage, clocks, kernel parameters, or process affinity.
class PixelEditionPreferences extends ChangeNotifier {
  PixelEditionPreferences._();

  static final PixelEditionPreferences instance = PixelEditionPreferences._();

  static const _fileName = 'pixel_edition_preferences.json';
  static const _validThemeModes = {'dark', 'light', 'system'};
  static const _validAccents = {
    'slate',
    'blue',
    'cyan',
    'violet',
    'emerald',
    'rose',
    'amber',
  };
  static const _validPerformanceProfiles = {'cool', 'balanced', 'max'};

  String _themeModeKey = 'dark';
  String _accentKey = 'blue';
  bool _amoledBlack = false;
  String _performanceProfile = 'balanced';
  bool _vulkanMemorySaver = true;
  bool _liveSamplingPreview = true;
  final Map<String, int> _modelThreadOverrides = {};
  bool _loaded = false;

  String get themeModeKey => _themeModeKey;
  String get accentKey => _accentKey;
  bool get amoledBlack => _amoledBlack;
  String get performanceProfile => _performanceProfile;
  bool get vulkanMemorySaver => _vulkanMemorySaver;
  bool get liveSamplingPreview => _liveSamplingPreview;
  bool get isLoaded => _loaded;
  Map<String, int> get modelThreadOverrides =>
      Map<String, int>.unmodifiable(_modelThreadOverrides);

  /// Model profiles are matched by filename, case-insensitively. A full path
  /// can be passed by processors; users only need to enter the model filename.
  String modelProfileKey(String modelPathOrName) {
    final parts = modelPathOrName.trim().split(RegExp(r'[/\\\\]'));
    return parts.isEmpty ? '' : parts.last.trim().toLowerCase();
  }

  int? modelThreadOverrideFor(String? modelPathOrName) {
    if (modelPathOrName == null || modelPathOrName.trim().isEmpty) return null;
    final key = modelProfileKey(modelPathOrName);
    return _modelThreadOverrides[key];
  }

  int effectiveCpuThreadsForModel(String? modelPathOrName) {
    final detected = detectedCpuCores;
    final override = modelThreadOverrideFor(modelPathOrName);
    if (override != null) return override.clamp(1, detected).toInt();
    return effectiveCpuThreads;
  }

  Future<void> setModelThreadOverride(
    String modelPathOrName,
    int threads,
  ) async {
    final key = modelProfileKey(modelPathOrName);
    if (key.isEmpty) return;
    _modelThreadOverrides[key] = threads.clamp(1, detectedCpuCores).toInt();
    notifyListeners();
    await _save();
  }

  Future<void> removeModelThreadOverride(String modelPathOrName) async {
    final key = modelProfileKey(modelPathOrName);
    if (_modelThreadOverrides.remove(key) == null) return;
    notifyListeners();
    await _save();
  }

  ThemeMode get themeMode {
    switch (_themeModeKey) {
      case 'light':
        return ThemeMode.light;
      case 'system':
        return ThemeMode.system;
      case 'dark':
      default:
        return ThemeMode.dark;
    }
  }

  /// Number of CPUs currently allowed to this app by Android, when readable.
  int? get androidAllowedCpuSlots =>
      PixelCpuTopology.readProcessAllowedCpuCount();

  /// Device topology values are diagnostics; they do not override the app mask.
  int? get devicePossibleCpuSlots =>
      PixelCpuTopology.readPossibleCpuCount();

  int? get deviceOnlineCpuSlots =>
      PixelCpuTopology.readOnlineCpuCount();

  int get runtimeProcessorCount => Platform.numberOfProcessors;

  /// Legacy native estimate is retained for comparison, not used to cap workers
  /// when Android's process CPU mask or online CPU list is available.
  int? get legacyNativeCoreEstimate {
    try {
      final count = FFIBindings.getCores();
      return count > 0 ? count : null;
    } catch (_) {
      // FFI may not be initialized yet in tests or non-Android previews.
      return null;
    }
  }

  String get cpuDetectionSource {
    if (androidAllowedCpuSlots != null) {
      return '/proc/self/status (Cpus_allowed_list)';
    }
    if (deviceOnlineCpuSlots != null) {
      return '/sys/devices/system/cpu/online';
    }
    if (runtimeProcessorCount > 0) return 'Dart runtime';
    if (legacyNativeCoreEstimate != null) return 'legacy native fallback';
    return 'safe fallback';
  }

  /// Maximum worker slots currently available to this process.
  ///
  /// Prefer Android's effective process CPU mask. The legacy native helper
  /// estimates physical cores and can under-report on Android devices whose
  /// topology sysfs files are restricted. It remains visible as a diagnostic.
  int get detectedCpuCores {
    final allowed = androidAllowedCpuSlots;
    if (allowed != null) return allowed.clamp(1, 64).toInt();

    final online = deviceOnlineCpuSlots;
    if (online != null) return online.clamp(1, 64).toInt();

    final visible = runtimeProcessorCount;
    if (visible > 0) return visible.clamp(1, 64).toInt();

    final nativeCount = legacyNativeCoreEstimate;
    if (nativeCount != null) return nativeCount.clamp(1, 64).toInt();

    return 4;
  }

  /// Recommended worker count for the selected profile.
  ///
  /// Cool and Balanced intentionally leave scheduling headroom for Android.
  /// Max uses the detected core count; it does not pin threads to CPU clusters.
  int get effectiveCpuThreads {
    final cores = detectedCpuCores;
    switch (_performanceProfile) {
      case 'cool':
        return cores < 4 ? cores : 4;
      case 'max':
        return cores;
      case 'balanced':
      default:
        return cores < 6 ? cores : 6;
    }
  }

  String get performanceProfileLabel {
    switch (_performanceProfile) {
      case 'cool':
        return 'Cool & Quiet';
      case 'max':
        return 'Max throughput';
      case 'balanced':
      default:
        return 'Balanced';
    }
  }

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final file = await _settingsFile();
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map) {
          final themeMode = decoded['themeMode']?.toString();
          final accent = decoded['accent']?.toString();
          final profile = decoded['performanceProfile']?.toString();
          if (themeMode != null && _validThemeModes.contains(themeMode)) {
            _themeModeKey = themeMode;
          }
          if (accent != null && _validAccents.contains(accent)) {
            _accentKey = accent;
          }
          if (profile != null && _validPerformanceProfiles.contains(profile)) {
            _performanceProfile = profile;
          }
          _amoledBlack = decoded['amoledBlack'] == true;
          final rawVulkanMemorySaver = decoded['vulkanMemorySaver'];
          if (rawVulkanMemorySaver is bool) {
            _vulkanMemorySaver = rawVulkanMemorySaver;
          }
          final rawLiveSamplingPreview = decoded['liveSamplingPreview'];
          if (rawLiveSamplingPreview is bool) {
            _liveSamplingPreview = rawLiveSamplingPreview;
          }
          final rawModelOverrides = decoded['modelThreadOverrides'];
          if (rawModelOverrides is Map) {
            for (final entry in rawModelOverrides.entries) {
              final key = entry.key.toString().trim().toLowerCase();
              final value = entry.value;
              if (key.isNotEmpty && value is num && value.toInt() > 0) {
                _modelThreadOverrides[key] =
                    value.toInt().clamp(1, detectedCpuCores).toInt();
              }
            }
          }
        }
      }
    } catch (_) {
      // A malformed optional preferences file must never block app startup.
    }
    notifyListeners();
  }

  Future<File> _settingsFile() async {
    final support = await getApplicationSupportDirectory();
    final directory = Directory('${support.path}/pixel_edition');
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    return File('${directory.path}/$_fileName');
  }

  Future<void> _save() async {
    try {
      final file = await _settingsFile();
      final temporary = File('${file.path}.tmp');
      await temporary.writeAsString(
        const JsonEncoder.withIndent('  ').convert({
          'themeMode': _themeModeKey,
          'accent': _accentKey,
          'amoledBlack': _amoledBlack,
          'performanceProfile': _performanceProfile,
          'vulkanMemorySaver': _vulkanMemorySaver,
          'liveSamplingPreview': _liveSamplingPreview,
          'modelThreadOverrides': _modelThreadOverrides,
        }),
        flush: true,
      );
      if (await file.exists()) {
        await file.delete();
      }
      await temporary.rename(file.path);
    } catch (_) {
      // Keep the in-memory preference even when storage is temporarily unavailable.
    }
  }

  Future<void> setThemeMode(String value) async {
    if (!_validThemeModes.contains(value) || value == _themeModeKey) return;
    _themeModeKey = value;
    notifyListeners();
    await _save();
  }

  Future<void> setAccent(String value) async {
    if (!_validAccents.contains(value) || value == _accentKey) return;
    _accentKey = value;
    notifyListeners();
    await _save();
  }

  Future<void> setAmoledBlack(bool value) async {
    if (value == _amoledBlack) return;
    _amoledBlack = value;
    notifyListeners();
    await _save();
  }

  Future<void> setPerformanceProfile(String value) async {
    if (!_validPerformanceProfiles.contains(value) ||
        value == _performanceProfile) {
      return;
    }
    _performanceProfile = value;
    notifyListeners();
    await _save();
  }

  Future<void> setLiveSamplingPreview(bool value) async {
    if (value == _liveSamplingPreview) return;
    _liveSamplingPreview = value;
    notifyListeners();
    await _save();
  }

  Future<void> setVulkanMemorySaver(bool value) async {
    if (value == _vulkanMemorySaver) return;
    _vulkanMemorySaver = value;
    notifyListeners();
    await _save();
  }

  Color _accentColor(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    switch (_accentKey) {
      case 'slate':
        return dark ? const Color(0xFF94A3B8) : const Color(0xFF475569);
      case 'cyan':
        return dark ? const Color(0xFF22D3EE) : const Color(0xFF0891B2);
      case 'violet':
        return dark ? const Color(0xFFA78BFA) : const Color(0xFF7C3AED);
      case 'emerald':
        return dark ? const Color(0xFF34D399) : const Color(0xFF059669);
      case 'rose':
        return dark ? const Color(0xFFFB7185) : const Color(0xFFE11D48);
      case 'amber':
        return dark ? const Color(0xFFFBBF24) : const Color(0xFFD97706);
      case 'blue':
      default:
        return dark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB);
    }
  }

  Color _onAccent(Color accent) =>
      accent.computeLuminance() > 0.48 ? Colors.black : Colors.white;

  ShadThemeData themeFor(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final accent = _accentColor(brightness);
    final blackBackground = dark && _amoledBlack;
    final scheme = dark
        ? ShadSlateColorScheme.dark(
            background: blackBackground
                ? Colors.black
                : const Color(0xFF020817),
            card: blackBackground
                ? const Color(0xFF070707)
                : const Color(0xFF020817),
            popover: blackBackground
                ? const Color(0xFF090909)
                : const Color(0xFF020817),
            primary: accent,
            primaryForeground: _onAccent(accent),
            ring: accent,
            selection: accent.withOpacity(0.30),
          )
        : ShadSlateColorScheme.light(
            background: const Color(0xFFFFFFFF),
            card: const Color(0xFFFAFAFA),
            popover: Colors.white,
            primary: accent,
            primaryForeground: _onAccent(accent),
            ring: accent,
            selection: accent.withOpacity(0.22),
          );

    return ShadThemeData(
      brightness: brightness,
      colorScheme: scheme,
    );
  }
}
