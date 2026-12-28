import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'generation_history_store.dart';

class GenerationHistoryPage extends StatefulWidget {
  const GenerationHistoryPage({super.key});

  @override
  State<GenerationHistoryPage> createState() => _GenerationHistoryPageState();
}

class _GenerationHistoryPageState extends State<GenerationHistoryPage> {
  List<GenerationHistoryItem> _items = [];
  bool _enabled = true;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final enabled = await GenerationHistoryStore.instance.isEnabled();
      final items = await GenerationHistoryStore.instance.loadAll();
      if (!mounted) return;
      setState(() {
        _enabled = enabled;
        _items = items;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not load history: $error')),
      );
    }
  }

  Future<void> _setEnabled(bool value) async {
    setState(() => _enabled = value);
    try {
      await GenerationHistoryStore.instance.setEnabled(value);
    } catch (error) {
      if (!mounted) return;
      setState(() => _enabled = !value);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not update history setting: $error')),
      );
    }
  }

  Future<void> _delete(GenerationHistoryItem item) async {
    try {
      await GenerationHistoryStore.instance.delete(item.id);
      await _refresh();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not delete image: $error')),
      );
    }
  }

  Future<void> _clearAll() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Clear generation history?'),
        content: const Text(
          'This deletes the local history copies and their details. Images already saved to your gallery are not affected.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Clear history'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await GenerationHistoryStore.instance.clear();
      await _refresh();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not clear history: $error')),
      );
    }
  }

  Future<void> _openItem(GenerationHistoryItem item) async {
    final file = await GenerationHistoryStore.instance.imageFile(item);
    if (!await file.exists() || !mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _HistoryImagePage(item: item, file: file),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Generation History'),
        actions: [
          if (_items.isNotEmpty)
            IconButton(
              tooltip: 'Clear history',
              onPressed: _clearAll,
              icon: const Icon(Icons.delete_sweep_outlined),
            ),
        ],
      ),
      body: Column(
        children: [
          SwitchListTile(
            title: const Text('Save a local history copy'),
            subtitle: const Text(
              'Keeps up to 30 generated images inside this app. Does not upload anything.',
            ),
            value: _enabled,
            onChanged: _setEnabled,
          ),
          const Divider(height: 1),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _items.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.history, size: 52),
                              const SizedBox(height: 12),
                              Text(
                                _enabled
                                    ? 'No generated images saved yet'
                                    : 'Local history is turned off',
                                style: Theme.of(context).textTheme.titleMedium,
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 8),
                              const Text(
                                'Your original images are still saved to the gallery when the generation screen reports a successful save.',
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ),
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: _refresh,
                        child: ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: _items.length,
                          separatorBuilder: (_, __) =>
                              const Divider(height: 16),
                          itemBuilder: (context, index) {
                            final item = _items[index];
                            return ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: FutureBuilder<File>(
                                future: GenerationHistoryStore.instance
                                    .imageFile(item),
                                builder: (context, snapshot) {
                                  if (!snapshot.hasData) {
                                    return const SizedBox(
                                      width: 68,
                                      height: 68,
                                      child: Center(
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      ),
                                    );
                                  }
                                  return ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: Image.file(
                                      snapshot.data!,
                                      width: 68,
                                      height: 68,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, __, ___) =>
                                          const SizedBox(
                                        width: 68,
                                        height: 68,
                                        child: Icon(Icons.broken_image_outlined),
                                      ),
                                    ),
                                  );
                                },
                              ),
                              title: Text(
                                item.prompt.trim().isEmpty
                                    ? item.mode
                                    : item.prompt,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                '${item.mode} • ${item.width}×${item.height}\n'
                                '${item.createdAt.toLocal().toString().split('.').first}',
                                maxLines: 2,
                              ),
                              isThreeLine: true,
                              onTap: () => _openItem(item),
                              trailing: IconButton(
                                tooltip: 'Delete from history',
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () => _delete(item),
                              ),
                            );
                          },
                        ),
                      ),
          ),
        ],
      ),
    );
  }
}

class _HistoryImagePage extends StatelessWidget {
  final GenerationHistoryItem item;
  final File file;

  const _HistoryImagePage({required this.item, required this.file});

  Future<void> _copyText(BuildContext context, String text, String label) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('$label copied')),
    );
  }

  String _fullRecipe() {
    final lines = <String>[
      'Mode: ${item.mode}',
      if (item.modelName.isNotEmpty) 'Model: ${item.modelName}',
      'Resolution: ${item.width}x${item.height}',
      'Sampler: ${item.sampler}',
      'Seed: ${item.seed}',
      if (item.steps != null) 'Steps: ${item.steps}',
      if (item.cfgScale != null) 'CFG: ${item.cfgScale}',
      if (item.guidance != null) 'Guidance: ${item.guidance}',
      if (item.clipSkip != null) 'Clip skip: ${item.clipSkip}',
      '',
      'Prompt:',
      item.prompt,
      '',
      'Negative prompt:',
      item.negativePrompt,
    ];
    return lines.join('\\n');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(item.mode)),
      body: Column(
        children: [
          Expanded(
            child: Center(
              child: InteractiveViewer(
                minScale: 0.5,
                maxScale: 5,
                child: Image.file(file, fit: BoxFit.contain),
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.42,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${item.width}×${item.height} • ${item.sampler}'),
                    if (item.modelName.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text('Model: ${item.modelName}'),
                    ],
                    const SizedBox(height: 4),
                    Text('Seed: ${item.seed}'),
                    if (item.clipSkip != null) ...[
                      const SizedBox(height: 4),
                      Text('Clip skip: ${item.clipSkip}'),
                    ],
                    if (item.steps != null ||
                        item.cfgScale != null ||
                        item.guidance != null) ...[
                      const SizedBox(height: 4),
                      Text([
                        if (item.steps != null) '${item.steps} steps',
                        if (item.cfgScale != null) 'CFG ${item.cfgScale}',
                        if (item.guidance != null) 'Guidance ${item.guidance}',
                      ].join(' • ')),
                    ],
                    const SizedBox(height: 10),
                    const Text('Prompt'),
                    const SizedBox(height: 4),
                    SelectableText(
                      item.prompt.isEmpty ? '(No prompt)' : item.prompt,
                    ),
                    const SizedBox(height: 8),
                    if (item.negativePrompt.isNotEmpty) ...[
                      const Text('Negative prompt'),
                      const SizedBox(height: 4),
                      SelectableText(item.negativePrompt),
                      const SizedBox(height: 8),
                    ],
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        TextButton.icon(
                          onPressed: () =>
                              _copyText(context, item.prompt, 'Prompt'),
                          icon: const Icon(Icons.copy, size: 16),
                          label: const Text('Copy prompt'),
                        ),
                        if (item.negativePrompt.isNotEmpty)
                          TextButton.icon(
                            onPressed: () => _copyText(
                              context,
                              item.negativePrompt,
                              'Negative prompt',
                            ),
                            icon: const Icon(Icons.block_outlined, size: 16),
                            label: const Text('Copy negative'),
                          ),
                        TextButton.icon(
                          onPressed: () => _copyText(
                            context,
                            _fullRecipe(),
                            'Generation recipe',
                          ),
                          icon: const Icon(Icons.content_copy, size: 16),
                          label: const Text('Copy full recipe'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          ),
        ],
      ),
    );
  }
}
