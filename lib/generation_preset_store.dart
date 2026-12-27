import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// A saved set of generation parameters. The prompt and negative prompt are
/// intentionally excluded so personal text is not silently stored.
class GenerationPreset {
  final String name;
  final String modelName;
  final DateTime createdAt;
  final Map<String, dynamic> settings;

  const GenerationPreset({
    required this.name,
    required this.modelName,
    required this.createdAt,
    required this.settings,
  });

  Map<String, dynamic> toJson() => {
        'name': name,
        'modelName': modelName,
        'createdAt': createdAt.toIso8601String(),
        'settings': settings,
      };

  factory GenerationPreset.fromJson(Map<String, dynamic> json) {
    final rawSettings = json['settings'];
    if (rawSettings is! Map) {
      throw const FormatException('Preset settings are missing.');
    }

    return GenerationPreset(
      name: (json['name'] ?? '').toString(),
      modelName: (json['modelName'] ?? '').toString(),
      createdAt: DateTime.tryParse((json['createdAt'] ?? '').toString()) ??
          DateTime.fromMillisecondsSinceEpoch(0),
      settings: Map<String, dynamic>.from(rawSettings),
    );
  }
}

/// Stores presets in app-private storage; no storage permission is required.
class GenerationPresetStore {
  static const String _fileName = 'generation_presets.json';

  Future<File> _getFile() async {
    final supportDirectory = await getApplicationSupportDirectory();
    final presetDirectory =
        Directory('\${supportDirectory.path}/pixel_edition');
    if (!await presetDirectory.exists()) {
      await presetDirectory.create(recursive: true);
    }
    return File('\${presetDirectory.path}/$_fileName');
  }

  Future<List<GenerationPreset>> loadAll() async {
    final file = await _getFile();
    if (!await file.exists()) return [];

    final raw = await file.readAsString();
    if (raw.trim().isEmpty) return [];

    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      throw const FormatException('The preset file has an invalid format.');
    }

    return decoded
        .whereType<Map>()
        .map((value) => GenerationPreset.fromJson(
              Map<String, dynamic>.from(value),
            ))
        .where((preset) => preset.name.trim().isNotEmpty)
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  Future<void> save(GenerationPreset preset) async {
    final presets = await loadAll();
    presets.removeWhere(
      (item) => item.name.toLowerCase() == preset.name.toLowerCase(),
    );
    presets.add(preset);

    final file = await _getFile();
    await file.writeAsString(
      const JsonEncoder.withIndent('  ')
          .convert(presets.map((item) => item.toJson()).toList()),
      flush: true,
    );
  }

  Future<void> delete(String name) async {
    final presets = await loadAll();
    presets.removeWhere(
      (item) => item.name.toLowerCase() == name.toLowerCase(),
    );

    final file = await _getFile();
    await file.writeAsString(
      const JsonEncoder.withIndent('  ')
          .convert(presets.map((item) => item.toJson()).toList()),
      flush: true,
    );
  }
}
