import 'package:flutter_test/flutter_test.dart';
import 'package:local_diffusion/pixel_cpu_topology.dart';

void main() {
  group('PixelCpuTopology.parseCpuList', () {
    test('counts a single CPU and a continuous range', () {
      expect(PixelCpuTopology.parseCpuList('0'), 1);
      expect(PixelCpuTopology.parseCpuList('0-7'), 8);
    });

    test('counts disjoint ranges and removes duplicate CPU IDs', () {
      expect(PixelCpuTopology.parseCpuList('0-3,3,6,8-9'), 7);
    });

    test('accepts surrounding whitespace', () {
      expect(PixelCpuTopology.parseCpuList(' 0-2, 5 '), 4);
    });

    test('rejects empty and malformed CPU lists', () {
      expect(PixelCpuTopology.parseCpuList(''), isNull);
      expect(PixelCpuTopology.parseCpuList('   '), isNull);
      expect(PixelCpuTopology.parseCpuList('0-3,broken'), isNull);
      expect(PixelCpuTopology.parseCpuList('3-1'), isNull);
      expect(PixelCpuTopology.parseCpuList('4096'), isNull);
    });
  });
}
