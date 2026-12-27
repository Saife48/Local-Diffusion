import 'package:flutter/material.dart';

import 'prompt_template_store.dart';

/// Local prompt helpers. Built-in suggestions and custom snippets append to
/// existing text; they never silently replace the user's prompt.
class PromptToolsButton extends StatelessWidget {
  final TextEditingController promptController;
  final TextEditingController negativePromptController;
  final ValueChanged<String> onPromptChanged;
  final ValueChanged<String> onNegativePromptChanged;

  const PromptToolsButton({
    super.key,
    required this.promptController,
    required this.negativePromptController,
    required this.onPromptChanged,
    required this.onNegativePromptChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: OutlinedButton.icon(
        onPressed: () => showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (_) => _PromptToolsSheet(
            promptController: promptController,
            negativePromptController: negativePromptController,
            onPromptChanged: onPromptChanged,
            onNegativePromptChanged: onNegativePromptChanged,
          ),
        ),
        icon: const Icon(Icons.auto_awesome, size: 18),
        label: const Text('Prompt tools'),
      ),
    );
  }
}

class _PromptToolsSheet extends StatefulWidget {
  final TextEditingController promptController;
  final TextEditingController negativePromptController;
  final ValueChanged<String> onPromptChanged;
  final ValueChanged<String> onNegativePromptChanged;

  const _PromptToolsSheet({
    required this.promptController,
    required this.negativePromptController,
    required this.onPromptChanged,
    required this.onNegativePromptChanged,
  });

  @override
  State<_PromptToolsSheet> createState() => _PromptToolsSheetState();
}

class _PromptToolsSheetState extends State<_PromptToolsSheet> {
  static const _styles = <(String, String)>[
    (
      'Photorealistic',
      'photorealistic, lifelike materials, natural skin texture, realistic lighting, fine surface detail',
    ),
    (
      'Portrait photography',
      'professional portrait photography, sharp focus on the eyes, natural skin texture, soft key light, realistic catchlights',
    ),
    (
      'Cinematic',
      'cinematic composition, controlled contrast, atmospheric depth, filmic color grading, intentional lighting',
    ),
    (
      'Product photography',
      'professional product photography, accurate materials and geometry, clean studio lighting, crisp details, uncluttered background',
    ),
    (
      'Landscape photography',
      'natural atmospheric perspective, realistic environmental detail, balanced exposure, carefully composed landscape photography',
    ),
    (
      'Illustration',
      'cohesive illustration style, clean linework, intentional shapes, balanced color palette, polished rendering',
    ),
  ];

  static const _negativePrompts = <(String, String)>[
    (
      'General artifact cleanup',
      'blurry, low resolution, jpeg artifacts, watermark, signature, text overlay, malformed anatomy, extra fingers, missing fingers, fused fingers, duplicate limbs',
    ),
    (
      'Photographic cleanup',
      'plastic-looking skin, over-smoothed skin, over-sharpening, unnatural colors, motion blur, compression artifacts, watermark, text overlay',
    ),
  ];

  List<PromptTemplate> _customTemplates = [];
  bool _loadingTemplates = true;

  @override
  void initState() {
    super.initState();
    _loadTemplates();
  }

  Future<void> _loadTemplates() async {
    final templates = await PromptTemplateStore.instance.loadAll();
    if (!mounted) return;
    setState(() {
      _customTemplates = templates;
      _loadingTemplates = false;
    });
  }

  void _append(TextEditingController controller, String addition) {
    final current = controller.text.trim();
    if (addition.trim().isEmpty) return;
    if (current.toLowerCase().contains(addition.trim().toLowerCase())) return;

    final updated = current.isEmpty ? addition : '$current, $addition';
    controller.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: updated.length),
    );
  }

  void _apply(String target, String text) {
    if (target == 'negative') {
      _append(widget.negativePromptController, text);
      widget.onNegativePromptChanged(widget.negativePromptController.text);
    } else {
      _append(widget.promptController, text);
      widget.onPromptChanged(widget.promptController.text);
    }
    Navigator.pop(context);
  }

  Future<void> _addCustomTemplate() async {
    final nameController = TextEditingController();
    final textController = TextEditingController();
    String target = 'prompt';

    final created = await showDialog<PromptTemplate>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Save custom prompt snippet'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameController,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Snippet name',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: target,
                  decoration: const InputDecoration(
                    labelText: 'Append to',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 'prompt',
                      child: Text('Positive prompt'),
                    ),
                    DropdownMenuItem(
                      value: 'negative',
                      child: Text('Negative prompt'),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) setDialogState(() => target = value);
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: textController,
                  minLines: 3,
                  maxLines: 6,
                  decoration: const InputDecoration(
                    labelText: 'Text to append',
                    alignLabelWithHint: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Saved locally on this device. A new snippet with the same name replaces the previous one.',
                  style: TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final name = nameController.text.trim();
                final text = textController.text.trim();
                if (name.isEmpty || text.isEmpty) return;
                Navigator.pop(
                  dialogContext,
                  PromptTemplate(
                    id: DateTime.now().microsecondsSinceEpoch.toString(),
                    name: name,
                    text: text,
                    target: target,
                  ),
                );
              },
              child: const Text('Save snippet'),
            ),
          ],
        ),
      ),
    );

    nameController.dispose();
    textController.dispose();

    if (created == null) return;
    try {
      await PromptTemplateStore.instance.save(created);
      await _loadTemplates();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save snippet: $error')),
      );
    }
  }

  Future<void> _deleteTemplate(PromptTemplate template) async {
    try {
      await PromptTemplateStore.instance.delete(template.id);
      await _loadTemplates();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not delete snippet: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          8,
          16,
          MediaQuery.of(context).viewInsets.bottom + 16,
        ),
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.78,
          child: ListView(
            children: [
              Text('Prompt styles', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 4),
              const Text(
                'Append an optional style phrase to your current prompt. You can edit or remove it afterwards.',
              ),
              const SizedBox(height: 8),
              ..._styles.map(
                (style) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.auto_awesome_outlined),
                  title: Text(style.$1),
                  subtitle: Text(
                    style.$2,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => _apply('prompt', style.$2),
                ),
              ),
              const Divider(height: 24),
              Text(
                'Negative prompt starters',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 4),
              const Text(
                'Negative prompts are checkpoint-dependent. Use only the parts that help your model; long negative prompts can sometimes hurt results.',
              ),
              const SizedBox(height: 8),
              ..._negativePrompts.map(
                (entry) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.block_outlined),
                  title: Text(entry.$1),
                  subtitle: Text(
                    entry.$2,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => _apply('negative', entry.$2),
                ),
              ),
              const Divider(height: 24),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'My prompt snippets',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Add custom snippet',
                    onPressed: _addCustomTemplate,
                    icon: const Icon(Icons.add_circle_outline),
                  ),
                ],
              ),
              if (_loadingTemplates)
                const Center(child: CircularProgressIndicator())
              else if (_customTemplates.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text('No custom snippets saved yet.'),
                )
              else
                ..._customTemplates.map(
                  (template) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      template.target == 'negative'
                          ? Icons.block_outlined
                          : Icons.bookmark_outline,
                    ),
                    title: Text(template.name),
                    subtitle: Text(
                      template.text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => _apply(template.target, template.text),
                    trailing: IconButton(
                      tooltip: 'Delete snippet',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => _deleteTemplate(template),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
