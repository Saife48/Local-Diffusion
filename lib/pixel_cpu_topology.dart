import 'dart:io';

/// Read-only CPU topology information for choosing a safe native worker limit.
///
/// The process mask comes from /proc/self/status. It reflects CPUs currently
/// permitted for this process by Android's scheduler/cpuset policy; it does not
/// pin threads or change any system scheduling settings.
class PixelCpuTopology {
  PixelCpuTopology._();

  static const int _maxCpuId = 4095;

  /// Counts Linux CPU-list syntax such as "0-3,6,8-9".
  ///
  /// Returns null for empty, malformed, reversed, or implausibly large lists.
  static int? parseCpuList(String value) {
    final normalized = value.trim();
    if (normalized.isEmpty) return null;

    final cpuIds = <int>{};
    for (final rawPart in normalized.split(',')) {
      final part = rawPart.trim();
      final match = RegExp(r'^(\d+)(?:-(\d+))?$').firstMatch(part);
      if (match == null) return null;

      final start = int.tryParse(match.group(1)!);
      final end = int.tryParse(match.group(2) ?? match.group(1)!);
      if (start == null ||
          end == null ||
          start < 0 ||
          end < start ||
          end > _maxCpuId) {
        return null;
      }

      for (var cpu = start; cpu <= end; cpu++) {
        cpuIds.add(cpu);
        if (cpuIds.length > _maxCpuId + 1) return null;
      }
    }

    return cpuIds.isEmpty ? null : cpuIds.length;
  }

  /// Current effective CPU list for this process/thread, when procfs permits it.
  static int? readProcessAllowedCpuCount() {
    try {
      final status = File('/proc/self/status').readAsStringSync();
      final match = RegExp(
        r'^Cpus_allowed_list:\s*(\S+)\s*$',
        multiLine: true,
      ).firstMatch(status);
      if (match == null) return null;
      return parseCpuList(match.group(1)!);
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// Number of CPU IDs the kernel reports as possible on this device.
  static int? readPossibleCpuCount() =>
      _readCpuListFile('/sys/devices/system/cpu/possible');

  /// Number of CPU IDs currently online according to sysfs.
  static int? readOnlineCpuCount() =>
      _readCpuListFile('/sys/devices/system/cpu/online');

  static int? _readCpuListFile(String path) {
    try {
      return parseCpuList(File(path).readAsStringSync());
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }
}
