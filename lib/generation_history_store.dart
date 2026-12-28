import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path_provider/path_provider.dart';

class GenerationHistoryItem {
  final String id;
  final String fileName;
  final String prompt;
  final String negativePrompt;
  final String modelName;
  final int? steps;
  final double? cfgScale;
  final double? guidance;
  final int? clipSkip;
  final String mode;
  final String sampler;
  final String seed;
  final int width;
  final int height;
  final DateTime createdAt;

  const GenerationHistoryItem({
    required this.id,
    required this.fileName,
    required this.prompt,
    this.negativePrompt = '',
    this.modelName = '',
    this.steps,
    this.cfgScale,
    this.guidance,
    this.clipSkip,
    required this.mode,
    required this.sampler,
    required this.seed,
    required this.width,
    required this.height,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'fileName': fileName,
        'prompt': prompt,
        'negativePrompt': negativePrompt,
        'modelName': modelName,
        'steps': steps,
        'cfgScale': cfgScale,
        'guidance': guidance,
        'clipSkip': clipSkip,
        'mode': mode,
        'sampler': sampler,
        'seed': seed,
        'width': width,
        'height': height,
        'createdAt': createdAt.toIso8601String(),
      };

  factory GenerationHistoryItem.fromJson(Map<String, dynamic> json) {
    return GenerationHistoryItem(
      id: (json['id'] ?? '').toString(),
      fileName: (json['fileName'] ?? '').toString(),
      prompt: (json['prompt'] ?? '').toString(),
      negativePrompt: (json['negativePrompt'] ?? '').toString(),
      modelName: (json['modelName'] ?? '').toString(),
      steps: (json['steps'] as num?)?.toInt(),
      cfgScale: (json['cfgScale'] as num?)?.toDouble(),
      guidance: (json['guidance'] as num?)?.toDouble(),
      clipSkip: (json['clipSkip'] as num?)?.toInt(),
      mode: (json['mode'] ?? 'Image generation').toString(),
      sampler: (json['sampler'] ?? '').toString(),
      seed: (json['seed'] ?? '').toString(),
      width: (json['width'] as num?)?.toInt() ?? 0,
      height: (json['height'] as num?)?.toInt() ?? 0,
      createdAt: DateTime.tryParse((json['createdAt'] ?? '').toString()) ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}

/// Private on-device history. It stores generated PNG copies and metadata in
/// the app sandbox, never uploads them, and keeps at most 30 items.
class GenerationHistoryStore {
  GenerationHistoryStore._();
  static final GenerationHistoryStore instance = GenerationHistoryStore._();

  static const int maxItems = 30;
  static const String _manifestName = 'history_index.json';

  Future<Directory> _directory() async {
    final root = await getApplicationSupportDirectory();
    final directory = Directory('${root.path}/pixel_edition/generation_history');
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    return directory;
  }

  Future<File> _manifest() async =>
      File('${(await _directory()).path}/$_manifestName');

  Future<Map<String, dynamic>> _readManifest() async {
    final file = await _manifest();
    if (!await file.exists()) return {'enabled': true, 'items': <dynamic>[]};
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map) {
        final map = Map<String, dynamic>.from(decoded);
        map['enabled'] = map['enabled'] is bool ? map['enabled'] : true;
        map['items'] = map['items'] is List ? map['items'] : <dynamic>[];
        return map;
      }
    } catch (_) {
      // A damaged history index must never break generation.
    }
    return {'enabled': true, 'items': <dynamic>[]};
  }

  Future<void> _writeManifest(Map<String, dynamic> manifest) async {
    final file = await _manifest();
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(jsonEncode(manifest), flush: true);
    if (await file.exists()) await file.delete();
    await temporary.rename(file.path);
  }

  Future<bool> isEnabled() async {
    final manifest = await _readManifest();
    return manifest['enabled'] != false;
  }

  Future<void> setEnabled(bool enabled) async {
    final manifest = await _readManifest();
    manifest['enabled'] = enabled;
    await _writeManifest(manifest);
  }

  Future<List<GenerationHistoryItem>> loadAll() async {
    final manifest = await _readManifest();
    final directory = await _directory();
    final result = <GenerationHistoryItem>[];
    for (final raw in manifest['items'] as List) {
      if (raw is! Map) continue;
      try {
        final item = GenerationHistoryItem.fromJson(
          Map<String, dynamic>.from(raw),
        );
        if (item.id.isEmpty || item.fileName.isEmpty) continue;
        if (await File('${directory.path}/${item.fileName}').exists()) {
          result.add(item);
        }
      } catch (_) {
        // Skip an invalid row but keep the rest of the history available.
      }
    }
    result.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return result;
  }

  Future<bool> add({
    required List<int> imageBytes,
    required String prompt,
    String negativePrompt = '',
    String modelName = '',
    int? steps,
    double? cfgScale,
    double? guidance,
    int? clipSkip,
    required int width,
    required int height,
    required String sampler,
    required String seed,
    required String mode,
  }) async {
    final manifest = await _readManifest();
    if (manifest['enabled'] == false) return false;

    final directory = await _directory();
    final now = DateTime.now();
    final suffix = Random.secure().nextInt(0x7fffffff).toRadixString(16);
    final id = '${now.microsecondsSinceEpoch}_$suffix';
    final fileName = '$id.png';
    await File('${directory.path}/$fileName').writeAsBytes(imageBytes, flush: true);

    final items = (manifest['items'] as List)
        .whereType<Map>()
        .map((entry) => Map<String, dynamic>.from(entry))
        .toList();
    items.insert(0, GenerationHistoryItem(
      id: id,
      fileName: fileName,
      prompt: prompt,
      negativePrompt: negativePrompt,
      modelName: modelName,
      steps: steps,
      cfgScale: cfgScale,
      guidance: guidance,
      clipSkip: clipSkip,
      mode: mode,
      sampler: sampler,
      seed: seed,
      width: width,
      height: height,
      createdAt: now,
    ).toJson());

    final removed = items.skip(maxItems).toList();
    final retained = items.take(maxItems).toList();
    manifest['items'] = retained;
    try {
      await _writeManifest(manifest);
    } catch (_) {
      final newImage = File('${directory.path}/$fileName');
      if (await newImage.exists()) await newImage.delete();
      rethrow;
    }

    for (final entry in removed) {
      final oldName = (entry['fileName'] ?? '').toString();
      if (oldName.isNotEmpty) {
        final oldFile = File('${directory.path}/$oldName');
        if (await oldFile.exists()) await oldFile.delete();
      }
    }
    return true;
  }

  Future<void> delete(String id) async {
    final manifest = await _readManifest();
    final directory = await _directory();
    final items = (manifest['items'] as List)
        .whereType<Map>()
        .map((entry) => Map<String, dynamic>.from(entry))
        .toList();
    final removed = items.where((item) => item['id'] == id).toList();
    items.removeWhere((item) => item['id'] == id);
    manifest['items'] = items;
    await _writeManifest(manifest);
    for (final entry in removed) {
      final name = (entry['fileName'] ?? '').toString();
      if (name.isNotEmpty) {
        final file = File('${directory.path}/$name');
        if (await file.exists()) await file.delete();
      }
    }
  }

  Future<void> clear() async {
    final manifest = await _readManifest();
    final directory = await _directory();
    for (final raw in manifest['items'] as List) {
      if (raw is! Map) continue;
      final name = (raw['fileName'] ?? '').toString();
      if (name.isEmpty) continue;
      final file = File('${directory.path}/$name');
      if (await file.exists()) await file.delete();
    }
    manifest['items'] = <dynamic>[];
    await _writeManifest(manifest);
  }

  Future<File> imageFile(GenerationHistoryItem item) async {
    final directory = await _directory();
    return File('${directory.path}/${item.fileName}');
  }
}
