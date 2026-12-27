import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

class PromptTemplate {
  final String id;
  final String name;
  final String text;
  final String target;

  const PromptTemplate({
    required this.id,
    required this.name,
    required this.text,
    required this.target,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'text': text,
        'target': target,
      };

  factory PromptTemplate.fromJson(Map<String, dynamic> json) {
    final target = (json['target'] ?? 'prompt').toString();
    return PromptTemplate(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      text: (json['text'] ?? '').toString(),
      target: target == 'negative' ? 'negative' : 'prompt',
    );
  }
}

/// Explicitly saved, app-private prompt fragments. Nothing is uploaded.
class PromptTemplateStore {
  PromptTemplateStore._();
  static final PromptTemplateStore instance = PromptTemplateStore._();

  static const int maxTemplates = 100;

  Future<File> _file() async {
    final support = await getApplicationSupportDirectory();
    final directory = Directory('${support.path}/pixel_edition');
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    return File('${directory.path}/prompt_templates.json');
  }

  Future<List<PromptTemplate>> loadAll() async {
    final file = await _file();
    if (!await file.exists()) return [];
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! List) return [];
      return decoded
          .whereType<Map>()
          .map((entry) => PromptTemplate.fromJson(
                Map<String, dynamic>.from(entry),
              ))
          .where((entry) =>
              entry.id.isNotEmpty &&
              entry.name.trim().isNotEmpty &&
              entry.text.trim().isNotEmpty)
          .toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    } catch (_) {
      return [];
    }
  }

  Future<void> save(PromptTemplate template) async {
    final templates = await loadAll();
    templates.removeWhere((entry) =>
        entry.id == template.id ||
        entry.name.trim().toLowerCase() == template.name.trim().toLowerCase());
    templates.add(template);
    if (templates.length > maxTemplates) {
      templates.removeRange(0, templates.length - maxTemplates);
    }
    final file = await _file();
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(
      const JsonEncoder.withIndent('  ')
          .convert(templates.map((entry) => entry.toJson()).toList()),
      flush: true,
    );
    if (await file.exists()) await file.delete();
    await temporary.rename(file.path);
  }

  Future<void> delete(String id) async {
    final templates = await loadAll();
    templates.removeWhere((entry) => entry.id == id);
    final file = await _file();
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(
      const JsonEncoder.withIndent('  ')
          .convert(templates.map((entry) => entry.toJson()).toList()),
      flush: true,
    );
    if (await file.exists()) await file.delete();
    await temporary.rename(file.path);
  }
}
