import 'package:flutter/material.dart';

/// Local, optional prompt phrase helpers. These never contact a remote service
/// and always append to the user's existing text rather than replacing it.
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

  static void _append(
    TextEditingController controller,
    String addition,
  ) {
    final current = controller.text.trim();
    final normalized = addition.toLowerCase();
    if (current.toLowerCase().contains(normalized)) return;

    final updated = current.isEmpty ? addition : '$current, $addition';
    controller.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: updated.length),
    );
  }

  Future<void> _open(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            8,
            16,
            MediaQuery.of(sheetContext).viewInsets.bottom + 16,
          ),
          child: SizedBox(
            height: MediaQuery.of(sheetContext).size.height * 0.72,
            child: ListView(
              children: [
                Text(
                  'Prompt styles',
                  style: Theme.of(sheetContext).textTheme.titleLarge,
                ),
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
                    onTap: () {
                      _append(promptController, style.$2);
                      onPromptChanged(promptController.text);
                      Navigator.pop(sheetContext);
                    },
                  ),
                ),
                const Divider(height: 24),
                Text(
                  'Negative prompt starters',
                  style: Theme.of(sheetContext).textTheme.titleLarge,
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
                    onTap: () {
                      _append(negativePromptController, entry.$2);
                      onNegativePromptChanged(negativePromptController.text);
                      Navigator.pop(sheetContext);
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: OutlinedButton.icon(
        onPressed: () => _open(context),
        icon: const Icon(Icons.auto_awesome, size: 18),
        label: const Text('Prompt tools'),
      ),
    );
  }
}
