import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';

/// Read-only, best-effort Android telemetry. It never changes device settings.
class PixelPerformanceMonitor extends StatefulWidget {
  final bool isGenerating;
  final double? stepsPerSecond;
  final int cpuThreads;
  const PixelPerformanceMonitor({
    super.key,
    this.isGenerating = false,
    this.stepsPerSecond,
    this.cpuThreads = 0,
  });

  @override
  State<PixelPerformanceMonitor> createState() => _PixelPerformanceMonitorState();
}

class _PixelPerformanceMonitorState extends State<PixelPerformanceMonitor> {
  Timer? _timer;
  bool _reading = false;
  bool _useRootTelemetry = false;
  bool _rootRetryBlocked = false;
  String _rootStatus = 'Root readings are off';
  Map<String, String> _rootFiles = {};
  DateTime? _lastRootReadAt;
  PixelPerformanceSnapshot? _snapshot;
  Map<String, List<int>> _previousCpu = {};

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<String?> _read(String path) async {
    try {
      return await File(path).readAsString();
    } catch (_) {
      return null;
    }
  }

  Future<String?> _readWithRoot(
      String path, Map<String, String> rootFiles) async {
    return await _read(path) ?? rootFiles[path];
  }

  Future<Map<String, String>> _readRootFiles() async {
    if (_rootRetryBlocked) return {};
    final lastRead = _lastRootReadAt;
    if (lastRead != null &&
        DateTime.now().difference(lastRead) < const Duration(seconds: 5)) {
      return _rootFiles;
    }
    _lastRootReadAt = DateTime.now();

    const script = r'''
read_one() {
  file="$1"
  [ -f "$file" ] || return
  printf '__PE_FILE__%s\n' "$file"
  cat "$file" 2>/dev/null
  printf '\n__PE_END__\n'
}
for file in /proc/meminfo /proc/stat /proc/swaps \
  /sys/block/zram*/disksize /sys/block/zram*/mm_stat \
  /sys/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_cur_freq \
  /sys/devices/system/cpu/cpufreq/policy*/scaling_cur_freq \
  /sys/class/devfreq/*/name /sys/class/devfreq/*/cur_freq \
  /sys/class/thermal/thermal_zone*/type /sys/class/thermal/thermal_zone*/temp
do
  read_one "$file"
done
''';

    try {
      final result = await Process.run('su', ['-c', script])
          .timeout(const Duration(seconds: 15));
      if (result.exitCode != 0) {
        _rootRetryBlocked = true;
        _rootStatus = 'Root command denied or unavailable (exit ' +
            result.exitCode.toString() + '). Toggle root off/on to retry.';
        return {};
      }

      final output = result.stdout.toString();
      final parsed = <String, String>{};
      String? currentPath;
      final buffer = StringBuffer();

      void saveCurrent() {
        if (currentPath != null) {
          parsed[currentPath!] = buffer.toString().trim();
        }
        currentPath = null;
        buffer.clear();
      }

      for (final line in output.split('\n')) {
        if (line.startsWith('__PE_FILE__')) {
          saveCurrent();
          currentPath = line.substring('__PE_FILE__'.length).trim();
        } else if (line.trim() == '__PE_END__') {
          saveCurrent();
        } else if (currentPath != null) {
          buffer.writeln(line);
        }
      }
      saveCurrent();

      final zramCount = parsed.keys
          .where((key) => key.contains('/sys/block/zram') && key.endsWith('/mm_stat'))
          .length;
      _rootStatus = parsed.isEmpty
          ? 'su ran, but no protected telemetry files were readable'
          : 'Root granted • ' + parsed.length.toString() +
              ' readings • ' + zramCount.toString() + ' zRAM device(s)';
      return parsed;
    } on ProcessException catch (error) {
      _rootRetryBlocked = true;
      _rootStatus = 'KernelSU su was not found: ' + error.message;
      return {};
    } on TimeoutException {
      _rootRetryBlocked = true;
      _rootStatus = 'Root request timed out. Toggle root off/on and approve Local Diffusion in KernelSU.';
      return {};
    } catch (error) {
      _rootRetryBlocked = true;
      _rootStatus = 'Root telemetry failed: ' + error.toString();
      return {};
    }
  }

  Future<void> _refresh() async {
    if (_reading) return;
    _reading = true;
    try {
      final rootFiles =
          _useRootTelemetry ? await _readRootFiles() : <String, String>{};
      _rootFiles = rootFiles;

      final mem = _parseMem(
          await _readWithRoot('/proc/meminfo', rootFiles) ?? '');
      final cpuCounters = _parseCpu(
          await _readWithRoot('/proc/stat', rootFiles) ?? '');
      final cpu = <String, double>{};
      for (final entry in cpuCounters.entries) {
        final old = _previousCpu[entry.key];
        if (old == null || entry.value.length < 4) continue;
        final now = entry.value;
        final count = now.length < old.length ? now.length : old.length;
        // Linux /proc/stat's last two counters are guest times already
        // included in user/nice. Exclude them to avoid double-counting.
        final counterCount = count > 8 ? 8 : count;
        var oldTotal = 0, newTotal = 0;
        for (var i = 0; i < counterCount; i++) {
          oldTotal += old[i];
          newTotal += now[i];
        }
        final oldIdle = old[3] + (count > 4 ? old[4] : 0);
        final newIdle = now[3] + (count > 4 ? now[4] : 0);
        final totalDelta = newTotal - oldTotal;
        if (totalDelta > 0) {
          cpu[entry.key] = ((totalDelta - (newIdle - oldIdle)) /
                  totalDelta *
                  100)
              .clamp(0.0, 100.0)
              .toDouble();
        }
      }
      _previousCpu = cpuCounters;

      final swap = _parseSwap(
          await _readWithRoot('/proc/swaps', rootFiles) ?? '');

      final zramDiskPaths = rootFiles.keys
          .where((key) =>
              key.contains('/sys/block/zram') && key.endsWith('/disksize'))
          .toList();
      final zramDiskPath = zramDiskPaths.isNotEmpty
          ? zramDiskPaths.first
          : '/sys/block/zram0/disksize';
      final zramStatsPath = zramDiskPath.replaceFirst('/disksize', '/mm_stat');
      final zramDisk = int.tryParse(
          (await _readWithRoot(zramDiskPath, rootFiles) ?? '').trim());
      final zramValues = (await _readWithRoot(zramStatsPath, rootFiles) ?? '')
          .trim()
          .split(RegExp(r'\s+'))
          .map(int.tryParse)
          .toList();
      final zramOriginal = zramValues.length > 0 ? zramValues[0] : null;
      final zramCompressed = zramValues.length > 1 ? zramValues[1] : null;
      final zramMemory = zramValues.length > 2 ? zramValues[2] : null;

      final frequencies = await _readCpuFrequencies(rootFiles);
      final gpuFrequency = await _readGpuFrequency(rootFiles);
      final thermals = await _readThermals(rootFiles);

      if (!mounted) return;
      setState(() {
        _snapshot = PixelPerformanceSnapshot(
          totalRamKb: mem['MemTotal'],
          availableRamKb: mem['MemAvailable'] ?? mem['MemFree'],
          freeRamKb: mem['MemFree'],
          swapTotalKb: swap.$1,
          swapUsedKb: swap.$2,
          zramDiskBytes: zramDisk,
          zramOriginalBytes: zramOriginal,
          zramCompressedBytes: zramCompressed,
          zramMemoryBytes: zramMemory,
          cpuUsage: cpu,
          cpuFrequenciesMhz: frequencies,
          gpuFrequencyMhz: gpuFrequency,
          thermalReadings: thermals,
          sampledAt: DateTime.now(),
        );
      });
    } catch (_) {
      // Monitoring is optional and must not interrupt generation.
    } finally {
      _reading = false;
    }
  }

  Map<String, int> _parseMem(String raw) {
    final values = <String, int>{};
    for (final line in raw.split('\n')) {
      final m = RegExp(r'^([A-Za-z_()]+):\s+(\d+)').firstMatch(line);
      if (m != null) values[m.group(1)!] = int.parse(m.group(2)!);
    }
    return values;
  }

  Map<String, List<int>> _parseCpu(String raw) {
    final values = <String, List<int>>{};
    for (final line in raw.split('\n')) {
      final m = RegExp(r'^(cpu\d*)\s+(.+)$').firstMatch(line.trim());
      if (m == null) continue;
      final fields = m.group(2)!.split(RegExp(r'\s+'));
      final counters = fields.map((v) => int.tryParse(v) ?? 0).toList();
      if (counters.length >= 4) values[m.group(1)!] = counters;
    }
    return values;
  }

  (int?, int?) _parseSwap(String raw) {
    var total = 0, used = 0;
    final lines = raw.split('\n');
    for (var i = 1; i < lines.length; i++) {
      final f = lines[i].trim().split(RegExp(r'\s+'));
      if (f.length < 4) continue;
      total += int.tryParse(f[2]) ?? 0;
      used += int.tryParse(f[3]) ?? 0;
    }
    return total == 0 ? (null, null) : (total, used);
  }

  Future<Map<String, double>> _readCpuFrequencies(
      Map<String, String> rootFiles) async {
    final result = <String, double>{};
    final count =
        Platform.numberOfProcessors > 16 ? 16 : Platform.numberOfProcessors;
    for (var i = 0; i < count; i++) {
      var raw = await _readWithRoot(
          '/sys/devices/system/cpu/cpu$i/cpufreq/scaling_cur_freq', rootFiles);
      raw ??= await _readWithRoot(
          '/sys/devices/system/cpu/cpufreq/policy$i/scaling_cur_freq',
          rootFiles);
      final khz = int.tryParse((raw ?? '').trim());
      if (khz != null && khz > 0) result['cpu$i'] = khz / 1000.0;
    }
    return result;
  }

  Future<double?> _readGpuFrequency(
      Map<String, String> rootFiles) async {
    final devicePaths = <String>{};
    try {
      final dir = Directory('/sys/class/devfreq');
      if (await dir.exists()) {
        await for (final item in dir.list(followLinks: true)) {
          if (item is Directory) devicePaths.add(item.path);
        }
      }
    } catch (_) {
      // Directory enumeration may also be restricted.
    }
    for (final key in rootFiles.keys) {
      if (key.startsWith('/sys/class/devfreq/') && key.endsWith('/name')) {
        devicePaths.add(key.substring(0, key.length - '/name'.length));
      }
    }
    for (final devicePath in devicePaths) {
      final node = devicePath.split('/').last.toLowerCase();
      final name = (await _readWithRoot(devicePath + '/name', rootFiles) ?? '')
          .toLowerCase();
      if (!node.contains('mali') && !name.contains('mali')) continue;
      final hz = int.tryParse(
          (await _readWithRoot(devicePath + '/cur_freq', rootFiles) ?? '').trim());
      if (hz != null && hz > 0) return hz / 1000000.0;
    }
    return null;
  }

  Future<List<ThermalReading>> _readThermals(
      Map<String, String> rootFiles) async {
    final result = <ThermalReading>[];
    final zones = <String>{};
    try {
      final dir = Directory('/sys/class/thermal');
      if (await dir.exists()) {
        await for (final item in dir.list(followLinks: true)) {
          if (item is Directory &&
              item.path.split('/').last.startsWith('thermal_zone')) {
            zones.add(item.path);
          }
        }
      }
    } catch (_) {
      // Thermal zone enumeration may be restricted.
    }
    for (final key in rootFiles.keys) {
      if (key.startsWith('/sys/class/thermal/thermal_zone') &&
          (key.endsWith('/type') || key.endsWith('/temp'))) {
        zones.add(key.substring(0, key.lastIndexOf('/')));
      }
    }

    for (final zone in zones) {
      final name = (await _readWithRoot(zone + '/type', rootFiles) ??
              'Thermal sensor')
          .trim();
      final raw = int.tryParse(
          (await _readWithRoot(zone + '/temp', rootFiles) ?? '').trim());
      if (raw == null || raw <= 0) continue;
      final celsius = raw >= 1000 ? raw / 1000.0 : raw.toDouble();
      if (celsius > 0 && celsius <= 130) {
        result.add(ThermalReading(name, celsius));
      }
    }
    result.sort((a, b) => b.celsius.compareTo(a.celsius));
    return result.take(6).toList();
  }

  String _kb(int? value) =>
      value == null ? 'Unavailable' : '${(value / 1024).toStringAsFixed(0)} MB';
  String _bytes(int? value) => value == null
      ? 'Unavailable'
      : '${(value / 1048576).toStringAsFixed(0)} MB';
  String _percent(double? value) =>
      value == null ? '—' : '${value.toStringAsFixed(0)}%';

  Widget _metric(String label, String value, {String? detail}) => Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: Theme.of(context).textTheme.labelSmall),
              const SizedBox(height: 3),
              Text(value,
                  style: Theme.of(context)
                      .textTheme
                      .titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700)),
              if (detail != null)
                Text(detail, style: Theme.of(context).textTheme.labelSmall),
            ],
          ),
        ),
      );

  Widget _coreRow(String name, double? usage, double? mhz) {
    final value = usage == null ? 'Sampling…' : _percent(usage);
    final frequency = mhz == null ? '' : ' • ${mhz.toStringAsFixed(0)} MHz';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(width: 48, child: Text(name.toUpperCase())),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                minHeight: 6,
                value: usage == null ? 0 : usage / 100,
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 112,
            child: Text('$value$frequency', textAlign: TextAlign.end,
                style: Theme.of(context).textTheme.labelSmall),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = _snapshot;
    final available = s?.availableRamKb;
    final total = s?.totalRamKb;
    final ramFraction = available != null && total != null && total > 0
        ? ((total - available) / total).clamp(0.0, 1.0).toDouble()
        : null;
    final cpuTotal = s?.cpuUsage['cpu'];
    final hottest = s != null && s.thermalReadings.isNotEmpty
        ? s.thermalReadings.first
        : null;

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: ExpansionTile(
        leading: const Icon(Icons.monitor_heart_outlined),
        title: const Text('Pixel performance'),
        subtitle: Text(s == null
            ? 'Reading device telemetry…'
            : 'RAM ${_kb(available)} available • CPU ${_percent(cpuTotal)}'),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        children: [
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('Use KernelSU root for hidden readings'),
            subtitle: Text(_rootStatus),
            value: _useRootTelemetry,
            onChanged: (enabled) async {
              setState(() {
                _useRootTelemetry = enabled;
                _rootRetryBlocked = false;
                _rootStatus = enabled
                    ? 'Requesting root access… approve Local Diffusion in KernelSU'
                    : 'Root readings are off';
                _rootFiles = {};
                _lastRootReadAt = null;
              });
              await _refresh();
            },
          ),
          if (_useRootTelemetry)
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Root is used only to read protected telemetry files. '
                'No CPU, GPU, zRAM or kernel settings are changed.',
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
          if (s == null)
            const Padding(
                padding: EdgeInsets.all(12),
                child: LinearProgressIndicator())
          else ...[
            Row(children: [
              _metric('RAM used',
                  total != null && available != null ? _kb(total - available) : 'Unavailable',
                  detail: 'of ${_kb(total)}'),
              _metric('RAM available', _kb(available)),
            ]),
            if (ramFraction != null) LinearProgressIndicator(value: ramFraction),
            Row(children: [
              _metric('Swap used', _kb(s.swapUsedKb),
                  detail: 'of ${_kb(s.swapTotalKb)}'),
              _metric('zRAM compressed', _bytes(s.zramCompressedBytes),
                  detail: 'RAM used: ${_bytes(s.zramMemoryBytes)}'),
            ]),
            Row(children: [
              _metric('CPU total', _percent(cpuTotal)),
              _metric('Mali GPU frequency',
                  s.gpuFrequencyMhz == null
                      ? 'Unavailable'
                      : '${s.gpuFrequencyMhz!.toStringAsFixed(0)} MHz'),
            ]),
            if (s.zramDiskBytes != null)
              Align(
                alignment: Alignment.centerLeft,
                child: Text('zRAM device size: ${_bytes(s.zramDiskBytes)}',
                    style: Theme.of(context).textTheme.labelSmall),
              ),
            const SizedBox(height: 8),
            Align(
                alignment: Alignment.centerLeft,
                child: Text('CPU core activity',
                    style: Theme.of(context).textTheme.titleSmall)),
            const SizedBox(height: 4),
            ...s.cpuUsage.entries
                .where((entry) => entry.key != 'cpu')
                .map((entry) => _coreRow(entry.key, entry.value,
                    s.cpuFrequenciesMhz[entry.key])),
            if (s.cpuUsage.keys.where((key) => key != 'cpu').isEmpty)
              const Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Per-core readings are being sampled.')),
            const SizedBox(height: 10),
            Align(
                alignment: Alignment.centerLeft,
                child: Text('Thermal sensors',
                    style: Theme.of(context).textTheme.titleSmall)),
            if (hottest != null && hottest.celsius >= 65)
              Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.thermostat,
                      size: 18,
                      color: hottest.celsius >= 80
                          ? Colors.redAccent
                          : Colors.orange,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        hottest.celsius >= 80
                            ? 'High thermal-zone reading. Consider pausing generation and letting the phone cool before continuing.'
                            : 'Elevated thermal-zone reading. Long generations may add heat; consider shorter runs or a lower resolution.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
            if (hottest == null)
              const Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Thermal readings unavailable on this build.'))
            else
              ...s.thermalReadings.map((reading) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(children: [
                      Expanded(
                          child: Text(reading.name,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall)),
                      Text('${reading.celsius.toStringAsFixed(1)} °C',
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: reading.celsius >= 80
                                    ? Colors.redAccent
                                    : reading.celsius >= 65
                                        ? Colors.orange
                                        : null,
                                fontWeight: FontWeight.w600,
                              )),
                    ]),
                  )),
            const Divider(height: 20),
            Row(children: [
              _metric('Native threads', widget.cpuThreads == 0
                  ? 'Auto'
                  : widget.cpuThreads.toString()),
              _metric('Generation', widget.isGenerating ? 'Running' : 'Idle'),
            ]),
            Row(children: [
              _metric('Average speed', widget.stepsPerSecond == null
                  ? '—'
                  : '${widget.stepsPerSecond!.toStringAsFixed(2)} steps/s'),
              const Spacer(),
            ]),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Read-only, best-effort readings. Android may restrict CPU, GPU, '
                'swap or thermal sensors. Unavailable values do not mean the '
                'hardware is inactive.',
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerRight,
              child: Text(
                'Updated ${TimeOfDay.fromDateTime(s.sampledAt).format(context)}',
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class PixelPerformanceSnapshot {
  final int? totalRamKb, availableRamKb, freeRamKb;
  final int? swapTotalKb, swapUsedKb;
  final int? zramDiskBytes, zramOriginalBytes, zramCompressedBytes, zramMemoryBytes;
  final Map<String, double> cpuUsage, cpuFrequenciesMhz;
  final double? gpuFrequencyMhz;
  final List<ThermalReading> thermalReadings;
  final DateTime sampledAt;

  const PixelPerformanceSnapshot({
    required this.totalRamKb,
    required this.availableRamKb,
    required this.freeRamKb,
    required this.swapTotalKb,
    required this.swapUsedKb,
    required this.zramDiskBytes,
    required this.zramOriginalBytes,
    required this.zramCompressedBytes,
    required this.zramMemoryBytes,
    required this.cpuUsage,
    required this.cpuFrequenciesMhz,
    required this.gpuFrequencyMhz,
    required this.thermalReadings,
    required this.sampledAt,
  });
}

class ThermalReading {
  final String name;
  final double celsius;
  const ThermalReading(this.name, this.celsius);
}
