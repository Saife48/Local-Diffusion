import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const MethodChannel _platformInfoChannel =
    MethodChannel('local_diffusion/platform_info');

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

    // Query Android NNAPI directly through the NDK. This distinguishes
    // dedicated accelerators from CPU and GPU devices.
    try {
      final raw = await _platformInfoChannel.invokeMethod<String>('nnapiDevices');
      if (raw == null || raw.isEmpty) {
        result['Android NNAPI devices'] = {'Probe': 'No response from native probe'};
      } else {
        final probe = jsonDecode(raw) as Map<String, dynamic>;
        final devices = (probe['devices'] as List<dynamic>? ?? const []);
        final nnapi = <String, String>{
          'API': probe['api']?.toString() ?? 'Android NNAPI',
          'Enumeration status': probe['enumerationStatus']?.toString() ?? 'unknown',
          'Runtime available': probe['available']?.toString() ?? 'unknown',
          'Device count': probe['deviceCount']?.toString() ?? 'unknown',
          'Dedicated ML accelerator exposed':
              probe['dedicatedAcceleratorExposed']?.toString() ?? 'unknown',
          'Dedicated ML accelerator count':
              probe['dedicatedAcceleratorCount']?.toString() ?? 'unknown',
        };
        for (var i = 0; i < devices.length; i++) {
          final device = devices[i] as Map<String, dynamic>;
          final prefix = 'Device $i ';
          nnapi['$prefix name'] = device['name']?.toString() ?? 'unavailable';
          nnapi['$prefix type'] = device['type']?.toString() ?? 'unavailable';
          nnapi['$prefix driver'] =
              device['driverVersion']?.toString() ?? 'unavailable';
          nnapi['$prefix feature level code'] =
              device['featureLevelCode']?.toString() ?? 'unavailable';
          nnapi['$prefix query status'] =
              'device=${device['deviceStatus']}, type=${device['typeStatus']}, '
              'name=${device['nameStatus']}, version=${device['versionStatus']}, '
              'feature=${device['featureLevelStatus']}';
        }
        if (devices.isEmpty) {
          nnapi['Result'] =
              'NNAPI returned zero devices. This does not by itself identify why.';
        }
        result['Android NNAPI devices'] = nnapi;
      }
    } catch (error) {
      result['Android NNAPI devices'] = {'Probe error': error.toString()};
    }

    return PixelHardwareSnapshot(result);
  }

  String toPrettyJson() => const JsonEncoder.withIndent('  ').convert({
        'generatedAt': DateTime.now().toIso8601String(),
        'sections': sections,
      });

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
  bool _benchmarkRunning = false;
  String? _benchmarkReport;
  bool _blockSuiteRunning = false;
  String? _blockSuiteReport;
  @override
  void initState() { super.initState(); _future = PixelHardwareSnapshot.collect(); }
  void _refresh() => setState(() => _future = PixelHardwareSnapshot.collect());

  Future<void> _runNnapiBenchmark() async {
    if (_benchmarkRunning) return;
    setState(() {
      _benchmarkRunning = true;
      _benchmarkReport = null;
    });
    try {
      final raw = await _platformInfoChannel.invokeMethod<String>(
        'nnapiConv2dBenchmark',
      );
      final decoded = raw == null ? <String, dynamic>{'error': 'No benchmark response'} : jsonDecode(raw);
      if (!mounted) return;
      setState(() {
        _benchmarkReport = const JsonEncoder.withIndent('  ').convert(decoded);
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _benchmarkReport = 'Benchmark failed: $error');
    } finally {
      if (mounted) setState(() => _benchmarkRunning = false);
    }
  }

  Future<void> _runDiffusionBlockSuite() async {
    if (_blockSuiteRunning) return;
    setState(() {
      _blockSuiteRunning = true;
      _blockSuiteReport = null;
    });
    try {
      final raw = await _platformInfoChannel.invokeMethod<String>(
        'nnapiDiffusionBlockSuite',
      );
      final decoded = raw == null
          ? <String, dynamic>{'error': 'No benchmark response'}
          : jsonDecode(raw);
      if (!mounted) return;
      setState(() {
        _blockSuiteReport = const JsonEncoder.withIndent('  ').convert(decoded);
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _blockSuiteReport = 'Diffusion-block suite failed: $error');
    } finally {
      if (mounted) setState(() => _blockSuiteRunning = false);
    }
  }

  Future<void> _copyReport() async {
    try {
      final snapshot = await _future;
      await Clipboard.setData(ClipboardData(text: snapshot.toPrettyJson()));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Diagnostic report copied. Paste it into this chat.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not copy diagnostic report: $error')),
      );
    }
  }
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
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton.icon(
                  onPressed: _copyReport,
                  icon: const Icon(Icons.copy),
                  label: const Text('Copy report'),
                ),
                IconButton(
                  onPressed: _refresh,
                  icon: const Icon(Icons.refresh),
                  tooltip: 'Refresh diagnostics',
                ),
              ],
            ),
            for (final section in state.data!.sections.entries) ...[
              Padding(padding: const EdgeInsets.only(top: 10), child: Text(section.key, style: const TextStyle(fontWeight: FontWeight.w600))),
              if (section.value.isEmpty) const Text('Unavailable without additional permission.', style: TextStyle(fontSize: 12)),
              for (final entry in section.value.entries)
                Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Row(children: [
                  Expanded(child: Text(entry.key, style: const TextStyle(fontSize: 12))),
                  Flexible(child: Text(entry.value, textAlign: TextAlign.end, style: const TextStyle(fontSize: 12))),
                ])),
            ],
            const Divider(height: 24),
            const Text(
              'Tensor G2 accelerator workload test',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            const Text(
              'Runs small INT8 and FP16 2D convolution tests. The accelerator is selected by itself, then compared with the NNAPI CPU reference. This does not generate an image.',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: _benchmarkRunning ? null : _runNnapiBenchmark,
                icon: _benchmarkRunning
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.speed),
                label: Text(_benchmarkRunning ? 'Running benchmark…' : 'Run TPU benchmark'),
              ),
            ),
            if (_benchmarkReport != null) ...[
              const SizedBox(height: 8),
              const Text(
                'Benchmark report',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              SelectableText(
                _benchmarkReport!,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
              ),
            ],
            const Divider(height: 24),
            const Text(
              'Diffusion-block compatibility suite (FP16)',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            const Text(
              'Tests small and larger UNet-like residual/SiLU tensors, medium and large matrix multiplication/attention, plus isolated GroupNorm primitives (MEAN, SUB, MUL and RSQRT with rank and broadcast variants). Each graph is compiled for the TPU alone and separately for the NNAPI CPU reference. Bitwise and numerical output equality are reported separately.',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: _blockSuiteRunning ? null : _runDiffusionBlockSuite,
                icon: _blockSuiteRunning
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.account_tree_outlined),
                label: Text(
                  _blockSuiteRunning
                      ? 'Running diffusion-block suite…'
                      : 'Run diffusion-block suite',
                ),
              ),
            ),
            if (_blockSuiteReport != null) ...[
              const SizedBox(height: 8),
              const Text(
                'Diffusion-block report',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              SelectableText(
                _blockSuiteReport!,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
              ),
            ],
          ]);
        },
      ))),
    ],
  );
}