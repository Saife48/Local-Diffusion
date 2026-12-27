import 'package:flutter/material.dart';

/// A clearly labelled, persistent preview visibility control shared by every
/// generation screen. Hiding the preview never discards the generated image.
class GeneratedPreviewPanel extends StatelessWidget {
  final Widget image;
  final bool visible;
  final ValueChanged<bool> onVisibilityChanged;
  final bool centered;

  const GeneratedPreviewPanel({
    super.key,
    required this.image,
    required this.visible,
    required this.onVisibilityChanged,
    this.centered = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: color,
              side: BorderSide(color: color.withOpacity(0.75)),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              visualDensity: VisualDensity.compact,
            ),
            icon: Icon(
              visible
                  ? Icons.visibility_off_outlined
                  : Icons.visibility_outlined,
              size: 18,
            ),
            label: Text(visible ? 'Hide image preview' : 'Show image preview'),
            onPressed: () => onVisibilityChanged(!visible),
          ),
        ),
        if (visible)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: centered ? Center(child: image) : image,
          ),
      ],
    );
  }
}
