import 'package:flutter/material.dart';

/// A reusable, compact help affordance for individual settings.
///
/// The user can tap the information icon to reveal a short explanation below
/// the setting. It does not change the wrapped control's behavior or value.
class SettingHelp extends StatefulWidget {
  final Widget child;
  final String message;

  const SettingHelp({
    super.key,
    required this.child,
    required this.message,
  });

  @override
  State<SettingHelp> createState() => _SettingHelpState();
}

class _SettingHelpState extends State<SettingHelp>
    with TickerProviderStateMixin {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: widget.child),
            SizedBox(
              width: 32,
              height: 32,
              child: IconButton(
                tooltip: _expanded ? 'Hide explanation' : 'Explain this setting',
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                onPressed: () => setState(() => _expanded = !_expanded),
                icon: Icon(
                  _expanded ? Icons.info : Icons.info_outline,
                  color: _expanded
                      ? colors.primary
                      : colors.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeInOut,
          alignment: Alignment.topCenter,
          child: _expanded
              ? Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(top: 4, bottom: 4),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHighest.withOpacity(0.55),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: colors.outlineVariant.withOpacity(0.55),
                    ),
                  ),
                  child: Text(
                    widget.message,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          height: 1.35,
                        ),
                  ),
                )
              : const SizedBox(width: double.infinity, height: 0),
        ),
      ],
    );
  }
}
