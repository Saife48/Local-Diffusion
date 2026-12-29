import 'dart:io';
import 'package:flutter/material.dart';

/// Read-only Android/Linux resource telemetry. It never writes sysfs values
/// or changes CPU/GPU clocks, governors, affinity, or kernel parameters.
class PixelHardwareSnapshot {
  const PixelHardwareSnapshot(this.sections);
  final Map<String, Map<String, String>> sections;

  static Future<PixelHardwareSnapshot> collect() async {
    final result = <String, Map<String, String>>{};
    final mem = await _read('/proc/meminfo');
    final memory = <String, String>{};
    for (final key in ['MemTotal', 'MemAvailable', 'MemFree', 'SwapTotal', 'SwapFree']) {
      final m = RegExp('^' + key + r':\s+(\d+)\s+kB', multiLine: true).firstMatch(mem);
      if (m != null) memory[key] = (int.parse(m.group(1)!) ~/ 1024).toString() + ' MB';
    }
    result['System memory'] = memory;

    final cpu = <String, String>{};
    cpu['Online CPU IDs'] = (await _read('/sys/devices/system/cpu/online')).trim();
    final status = await _read('/proc/self/status');
    final allowed = RegExp(r'^Cpus_allowed_list:\s*(\S+)', multiLine: true).firstMatch(status);
    cpu['App-allowed CPU IDs'] = allowed?.group(1) ?? 'unavailable';
    try {
      await for (final e in Directory('/sys/devices/system/cpu').list(followLinks: false)) {
        if (e is! Directory) continue;
        final id = e.path.split('/').last;
        if (!RegExp(r'^cpu\d+$').hasMatch(id)) continue;
        final cur = int.tryParse((await _read(e.path + '/cpufreq/scaling_cur_freq')).trim());
        final max = int.tryParse((await _read(e.path + '/cpufreq/cpuinfo_max_freq')).trim());
        if (cur != null && max != null && max > 0) cpu[id] = (cur ~/ 1000).toString() + ' / ' + (max ~/ 1000).toString() + ' MHz';
      }
    } catch (_) {}
    result['CPU (current / reported max)'] = cpu;

    final gpu = <String, String>{};
    try {
      await for (final e in Directory('/sys/class/devfreq').list(followLinks: true)) {
        final name = e.path.split('/').last;
        if (!RegExp(r'(gpu|mali|3d)', caseSensitive: false).hasMatch(name)) continue;
        final cur = (await _read(e.path + '/cur_freq')).trim();
        final gov = (await _read(e.path + '/governor')).trim();
        if (cur.isNotEmpty) gpu[name + ' frequency'] = cur + ' Hz';
        if (gov.isNotEmpty) gpu[name + ' governor'] = gov;
      }
    } catch (_) {}
    result['Mali / GPU devfreq'] = gpu;

    final thermal = <String, String>{};
    try {
      await for (final e in Directory('/sys/class/thermal').list(followLinks: true)) {
        if (e is! Directory) continue;
        final name = e.path.split('/').last;
        if (!RegExp(r'^thermal_zone\d+$').hasMatch(name)) continue;
        final type = (await _read(e.path + '/type')).trim();
        final temp = int.tryParse((await _read(e.path + '/temp')).trim());
        if (temp != null) thermal[type.isEmpty ? name : type] = (temp / 1000).toStringAsFixed(1) + ' °C';
      }
    } catch (_) {}
    result['Thermal zones'] = thermal;

    final psi = await _read('/proc/pressure/memory');
    result['Memory pressure (PSI)'] = {
      for (final line in psi.split('\n'))
        if (line.trim().isNotEmpty) line.split(' ').first: line.trim(),
    };
    final zram = <String, String>{};
    for (final file in ['mm_stat', 'mem_used_total', 'comp_algorithm', 'disksize']) {
      final value = (await _read('/sys/block/zram0/' + file)).trim();
      if (value.isNotEmpty) zram[file] = value;
    }
    result['zRAM'] = zram;
    return PixelHardwareSnapshot(result);
  }

  static Future<String> _read(String path) async {
    try { return await File(path).readAsString(); } catch (_) { return ''; }
  }
}

class PixelHardwareDiagnosticsCard extends StatefulWidget {
  const PixelHardwareDiagnosticsCard({super.key});
  @override
  State<PixelHardwareDiagnosticsCard> createState() => _PixelHardwareDiagnosticsCardState();
}

class _PixelHardwareDiagnosticsCardState extends State<PixelHardwareDiagnosticsCard> {
  late Future<PixelHardwareSnapshot> _future;
  @override
  void initState() { super.initState(); _future = PixelHardwareSnapshot.collect(); }
  void _refresh() => setState(() => _future = PixelHardwareSnapshot.collect());
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('Hardware diagnostics', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8),
      Card(child: Padding(padding: const EdgeInsets.all(16), child: FutureBuilder<PixelHardwareSnapshot>(
        future: _future,
        builder: (context, state) {
          if (state.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          if (state.hasError || state.data == null) return const Text('Diagnostics unavailable on this Android build.');
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Read-only telemetry. Refresh after a generation or crash. Android may restrict some values.'),
            Align(alignment: Alignment.centerRight, child: IconButton(onPressed: _refresh, icon: const Icon(Icons.refresh), tooltip: 'Refresh diagnostics')),
            for (final section in state.data!.sections.entries) ...[
              Padding(padding: const EdgeInsets.only(top: 10), child: Text(section.key, style: const TextStyle(fontWeight: FontWeight.w600))),
              if (section.value.isEmpty) const Text('Unavailable without additional permission.', style: TextStyle(fontSize: 12)),
              for (final entry in section.value.entries)
                Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Row(children: [
                  Expanded(child: Text(entry.key, style: const TextStyle(fontSize: 12))),
                  Flexible(child: Text(entry.value, textAlign: TextAlign.end, style: const TextStyle(fontSize: 12))),
                ])),
            ],
          ]);
        },
      ))),
    ],
  );
}