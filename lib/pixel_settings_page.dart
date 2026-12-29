import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import 'ffi_bindings.dart';
import 'pixel_edition_preferences.dart';
import 'pixel_hardware_diagnostics.dart';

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
        final allowedCpuSlots = preferences.androidAllowedCpuSlots;
        final possibleCpuSlots = preferences.devicePossibleCpuSlots;
        final onlineCpuSlots = preferences.deviceOnlineCpuSlots;
        final runtimeProcessors = preferences.runtimeProcessorCount;
        final nativeCoreEstimate = preferences.legacyNativeCoreEstimate;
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
                          'Uses all CPU worker slots currently available to the app. May increase heat and battery use.',
                        ),
                      ),
                      const Divider(),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Maximum selectable CPU workers'),
                        trailing: Text(
                          maximum.toString(),
                          style: theme.textTheme.h4,
                        ),
                      ),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('CPU slots allowed to this app'),
                        trailing: Text(allowedCpuSlots?.toString() ?? 'Unavailable'),
                      ),
                      if (possibleCpuSlots != null)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Device CPU IDs (possible)'),
                          trailing: Text(possibleCpuSlots.toString()),
                        ),
                      if (onlineCpuSlots != null)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('OS-online CPU IDs'),
                          trailing: Text(onlineCpuSlots.toString()),
                        ),
                      if (runtimeProcessors > 0)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Dart runtime execution units'),
                          trailing: Text(runtimeProcessors.toString()),
                        ),
                      if (nativeCoreEstimate != null)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Legacy native core estimate'),
                          subtitle: const Text('Diagnostic only; does not cap Android CPU slots.'),
                          trailing: Text(nativeCoreEstimate.toString()),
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
                      Text(
                        'Worker-limit source: ${preferences.cpuDetectionSource}. The limit prefers Android’s current process CPU mask, then the OS-online CPU list. The native worker count does not pin threads to Cortex-X1/A78 clusters, change CPU frequencies, or modify kernel settings. Vulkan GPU execution is still controlled by the Vulkan backend and driver.',
                        style: const TextStyle(fontSize: 12),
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
              const _ModelCpuProfiles(),
              const SizedBox(height: 22),
              const PixelHardwareDiagnosticsCard(),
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
                      const SizedBox(height: 14),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: preferences.liveSamplingPreview,
                        onChanged: preferences.setLiveSamplingPreview,
                        title: const Text('Live V2 sampling preview'),
                        subtitle: const Text(
                          'Show a lightweight intermediate image projection every 4 sampling steps when Native V2 is active. It adds some callback and memory overhead. Legacy backends continue to show progress only. Reload the model after changing.',
                        ),
                      ),
                      const SizedBox(height: 8),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: preferences.vulkanMemorySaver,
                        onChanged: (value) {
                          preferences.setVulkanMemorySaver(value);
                        },
                        title: const Text('Vulkan memory saver'),
                        subtitle: const Text(
                          'When Vulkan is active, keep CLIP and VAE on CPU, move ControlNet to CPU when loaded, and enable VAE tiling automatically. This can reduce peak GPU allocations, but may slow text-encoder and VAE work. The main diffusion steps still run on Vulkan, so this cannot guarantee a stutter-free phone. Reload the model after changing.',
                        ),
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


class _ModelCpuProfiles extends StatefulWidget {
  const _ModelCpuProfiles();

  @override
  State<_ModelCpuProfiles> createState() => _ModelCpuProfilesState();
}

class _ModelCpuProfilesState extends State<_ModelCpuProfiles> {
  final TextEditingController _modelNameController = TextEditingController();
  int _selectedThreads = 4;

  @override
  void dispose() {
    _modelNameController.dispose();
    super.dispose();
  }

  Future<void> _saveProfile() async {
    final name = _modelNameController.text.trim();
    if (name.isEmpty) return;
    final preferences = PixelEditionPreferences.instance;
    await preferences.setModelThreadOverride(name, _selectedThreads);
    if (!mounted) return;
    _modelNameController.clear();
    FocusScope.of(context).unfocus();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('CPU profile saved for ${preferences.modelProfileKey(name)}')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final preferences = PixelEditionPreferences.instance;
    return AnimatedBuilder(
      animation: preferences,
      builder: (context, _) {
        final maxThreads = preferences.detectedCpuCores;
        final selected = _selectedThreads.clamp(1, maxThreads).toInt();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Per-model CPU profiles',
              style: ShadTheme.of(context).textTheme.h3,
            ),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Set a separate inference worker count for a particular model. '
                      'The exact filename is matched without regard to letter case. '
                      'Models without an override use the global CPU profile above.',
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _modelNameController,
                      decoration: const InputDecoration(
                        labelText: 'Model filename',
                        hintText: 'example-model.safetensors',
                        helperText: 'Enter the exact model filename, including its extension.',
                        border: OutlineInputBorder(),
                      ),
                      textInputAction: TextInputAction.done,
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => _saveProfile(),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<int>(
                      value: selected,
                      decoration: const InputDecoration(
                        labelText: 'Inference workers',
                        border: OutlineInputBorder(),
                      ),
                      items: List.generate(
                        maxThreads,
                        (index) => DropdownMenuItem(
                          value: index + 1,
                          child: Text('${index + 1} worker${index == 0 ? '' : 's'}'),
                        ),
                      ),
                      onChanged: (value) {
                        if (value != null) {
                          setState(() => _selectedThreads = value);
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _modelNameController.text.trim().isEmpty
                            ? null
                            : _saveProfile,
                        icon: const Icon(Icons.save_outlined),
                        label: const Text('Save model profile'),
                      ),
                    ),
                    const Divider(height: 24),
                    if (preferences.modelThreadOverrides.isEmpty)
                      const Text('No model-specific CPU profiles saved yet.')
                    else
                      ...preferences.modelThreadOverrides.entries.map(
                        (entry) => ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            entry.key,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            '${entry.value} inference workers',
                          ),
                          trailing: IconButton(
                            tooltip: 'Remove model profile',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () =>
                                preferences.removeModelThreadOverride(entry.key),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
