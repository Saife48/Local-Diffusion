import 'package:flutter/material.dart';

import 'generation_preset_store.dart';

/// Reusable, app-private parameter presets for each generation mode.
///
/// Prompts, input images, masks and model files are deliberately excluded.
class GenerationPresetPanel extends StatefulWidget {
  final String mode;
  final String modelName;
  final bool enabled;
  final Map<String, dynamic> Function() captureSettings;
  final ValueChanged<Map<String, dynamic>> onApply;

  const GenerationPresetPanel({
    super.key,
    required this.mode,
    required this.modelName,
    required this.enabled,
    required this.captureSettings,
    required this.onApply,
  });

  @override
  State<GenerationPresetPanel> createState() => _GenerationPresetPanelState();
}

class _GenerationPresetPanelState extends State<GenerationPresetPanel> {
  final GenerationPresetStore _store = GenerationPresetStore();
  bool _working = false;

  String get _modeLabel {
    switch (widget.mode) {
      case 'text-to-image':
        return 'Text-to-Image';
      case 'img2img':
        return 'Img2Img';
      case 'inpainting':
        return 'Inpainting';
      case 'outpainting':
        return 'Outpainting';
      case 'scribble2img':
        return 'Scribble-to-Image';
      case 'photomaker':
        return 'PhotoMaker';
      default:
        return widget.mode;
    }
  }

  void _showNotice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  Future<void> _savePreset() async {
    if (!widget.enabled || _working) return;

    final nameController = TextEditingController();
    final presetName = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Save $_modeLabel preset'),
        content: TextField(
          controller: nameController,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Preset name',
            hintText: 'e.g. Soft portrait',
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

    setState(() => _working = true);
    try {
      final settings = <String, dynamic>{
        ...widget.captureSettings(),
        'generationMode': widget.mode,
      };
      await _store.save(
        GenerationPreset(
          name: presetName.trim(),
          modelName: widget.modelName,
          createdAt: DateTime.now(),
          settings: settings,
        ),
      );
      _showNotice('Saved "${presetName.trim()}" in $_modeLabel presets.');
    } catch (error) {
      _showNotice('Could not save preset: $error');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _loadPreset() async {
    if (!widget.enabled || _working) return;

    setState(() => _working = true);
    try {
      final presets = await _store.loadForMode(widget.mode);
      if (!mounted) return;
      if (presets.isEmpty) {
        _showNotice('No $_modeLabel presets saved yet.');
        return;
      }

      final selectedPreset = await showDialog<GenerationPreset>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text('Load $_modeLabel preset'),
          content: SizedBox(
            width: 360,
            height: 320,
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
                        : 'Saved with ${preset.modelName}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => Navigator.of(dialogContext).pop(preset),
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

      widget.onApply(Map<String, dynamic>.from(selectedPreset.settings));
      final savedModel = selectedPreset.modelName;
      if (savedModel.isNotEmpty &&
          savedModel != 'No model loaded' &&
          widget.modelName != savedModel) {
        _showNotice(
          'Preset loaded. It was saved with $savedModel; your current model '
          'is ${widget.modelName}. The model was not changed.',
        );
      } else {
        _showNotice('Loaded "${selectedPreset.name}".');
      }
    } catch (error) {
      _showNotice('Could not load presets: $error');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.bookmarks_outlined, size: 20),
                const SizedBox(width: 8),
                Text(
                  'Saved $_modeLabel presets',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'Saves generation settings only. Prompts, source images and masks '
              'are not stored. The model name is a reminder; loading a preset '
              'never switches models.',
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: widget.enabled && !_working ? _savePreset : null,
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('Save settings'),
                ),
                FilledButton.icon(
                  onPressed: widget.enabled && !_working ? _loadPreset : null,
                  icon: const Icon(Icons.folder_open_outlined),
                  label: const Text('Load preset'),
                ),
                if (_working)
                  const Padding(
                    padding: EdgeInsets.all(8),
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
