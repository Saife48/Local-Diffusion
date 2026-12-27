import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import 'ffi_bindings.dart';
import 'pixel_edition_preferences.dart';

class PixelSettingsPage extends StatelessWidget {
  const PixelSettingsPage({super.key});

  static const _accentNames = <String, String>{
    'slate': 'Slate',
    'blue': 'Blue',
    'cyan': 'Cyan',
    'violet': 'Violet',
    'emerald': 'Emerald',
    'rose': 'Rose',
    'amber': 'Amber',
  };

  @override
  Widget build(BuildContext context) {
    final preferences = PixelEditionPreferences.instance;
    final theme = ShadTheme.of(context);

    return AnimatedBuilder(
      animation: preferences,
      builder: (context, _) {
        final maximum = preferences.detectedCpuCores;
        final workers = preferences.effectiveCpuThreads;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Pixel Edition Settings'),
            backgroundColor: theme.colorScheme.background,
            elevation: 0,
          ),
          backgroundColor: theme.colorScheme.background,
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _sectionTitle(context, 'Appearance'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      DropdownButtonFormField<String>(
                        value: preferences.themeModeKey,
                        decoration: const InputDecoration(
                          labelText: 'Theme mode',
                          border: OutlineInputBorder(),
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 'dark',
                            child: Text('Dark'),
                          ),
                          DropdownMenuItem(
                            value: 'light',
                            child: Text('Light'),
                          ),
                          DropdownMenuItem(
                            value: 'system',
                            child: Text('Follow system'),
                          ),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            preferences.setThemeMode(value);
                          }
                        },
                      ),
                      const SizedBox(height: 14),
                      DropdownButtonFormField<String>(
                        value: preferences.accentKey,
                        decoration: const InputDecoration(
                          labelText: 'Accent colour',
                          border: OutlineInputBorder(),
                        ),
                        items: _accentNames.entries
                            .map(
                              (entry) => DropdownMenuItem(
                                value: entry.key,
                                child: Text(entry.value),
                              ),
                            )
                            .toList(),
                        onChanged: (value) {
                          if (value != null) preferences.setAccent(value);
                        },
                      ),
                      const SizedBox(height: 8),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: preferences.amoledBlack,
                        onChanged: preferences.setAmoledBlack,
                        title: const Text('True-black AMOLED background'),
                        subtitle: const Text(
                          'Uses black page backgrounds in dark mode. Card surfaces remain slightly raised.',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 22),
              _sectionTitle(context, 'Tensor G2 CPU profile'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      RadioListTile<String>(
                        value: 'cool',
                        groupValue: preferences.performanceProfile,
                        onChanged: (value) {
                          if (value != null) {
                            preferences.setPerformanceProfile(value);
                          }
                        },
                        title: const Text('Cool & Quiet'),
                        subtitle: const Text(
                          'Up to 4 inference workers. Leaves more CPU headroom for Android and background apps.',
                        ),
                      ),
                      RadioListTile<String>(
                        value: 'balanced',
                        groupValue: preferences.performanceProfile,
                        onChanged: (value) {
                          if (value != null) {
                            preferences.setPerformanceProfile(value);
                          }
                        },
                        title: const Text('Balanced'),
                        subtitle: const Text(
                          'Up to 6 inference workers. A sensible starting point for longer generations.',
                        ),
                      ),
                      RadioListTile<String>(
                        value: 'max',
                        groupValue: preferences.performanceProfile,
                        onChanged: (value) {
                          if (value != null) {
                            preferences.setPerformanceProfile(value);
                          }
                        },
                        title: const Text('Max throughput'),
                        subtitle: const Text(
                          'Uses all detected CPU cores as inference workers. May increase heat and battery use.',
                        ),
                      ),
                      const Divider(),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Detected CPU cores'),
                        trailing: Text(
                          maximum.toString(),
                          style: theme.textTheme.h4,
                        ),
                      ),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Selected inference workers'),
                        trailing: Text(
                          workers.toString(),
                          style: theme.textTheme.h4,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'This setting controls the native inference worker count only. Android still schedules those threads. It does not pin work to the Cortex-X1/A78 clusters, change CPU frequencies, or modify kernel settings.',
                        style: TextStyle(fontSize: 12),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Changes apply when a model is loaded again. Unload and reload an already-loaded model to apply a new profile.',
                        style: TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 22),
              _sectionTitle(context, 'Compute backend'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Currently loaded native backend: ${FFIBindings.getCurrentBackend()}',
                        style: theme.textTheme.p,
                      ),
                      if (FFIBindings.getLastBackendError() != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          FFIBindings.getLastBackendError()!,
                          style: const TextStyle(
                            color: Colors.orange,
                            fontSize: 12,
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      const Text(
                        'A Vulkan or OpenCL library loading successfully does not by itself prove that Mali-G710 inference is accelerated. Keep CPU as the known baseline until the same model and settings are benchmarked on each backend.',
                        style: TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),
              Text(
                'Pixel Edition settings are stored privately on this device. They do not change the original app model files or system-wide performance settings.',
                style: theme.textTheme.muted,
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _sectionTitle(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title,
        style: ShadTheme.of(context).textTheme.h3,
      ),
    );
  }
}
