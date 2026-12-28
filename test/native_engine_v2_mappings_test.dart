import 'package:flutter_test/flutter_test.dart';
import 'package:local_diffusion/ffi_bindings.dart';
import 'package:local_diffusion/native_engine_v2_mappings.dart';

void main() {
  group('Native Engine V2 option mappings', () {
    test('maps all legacy sampler choices to the pinned V2 names', () {
      const expected = <String>[
        'euler_a',
        'euler',
        'heun',
        'dpm2',
        'dpm++2s_a',
        'dpm++2m',
        'dpm++2mv2',
        'ipndm',
        'ipndm_v',
        'lcm',
        'ddim_trailing',
        'tcd',
      ];

      for (var i = 0; i < expected.length; i++) {
        expect(NativeEngineV2Mappings.sampler(i), expected[i]);
      }
      expect(
        () => NativeEngineV2Mappings.sampler(expected.length),
        throwsRangeError,
      );
    });

    test('maps all legacy scheduler choices', () {
      expect(NativeEngineV2Mappings.scheduler(Schedule.DEFAULT.index), isNull);
      expect(NativeEngineV2Mappings.scheduler(Schedule.DISCRETE.index), 'discrete');
      expect(NativeEngineV2Mappings.scheduler(Schedule.KARRAS.index), 'karras');
      expect(NativeEngineV2Mappings.scheduler(Schedule.EXPONENTIAL.index), 'exponential');
      expect(NativeEngineV2Mappings.scheduler(Schedule.AYS.index), 'ays');
      expect(NativeEngineV2Mappings.scheduler(Schedule.GITS.index), 'gits');
    });

    test('maps quantization names using upstream GGML case', () {
      expect(NativeEngineV2Mappings.weightType(SDType.NONE.index), 'auto');
      expect(NativeEngineV2Mappings.weightType(SDType.SD_TYPE_Q4_K.index), 'q4_K');
      expect(NativeEngineV2Mappings.weightType(SDType.SD_TYPE_Q5_K.index), 'q5_K');
      expect(NativeEngineV2Mappings.weightType(SDType.SD_TYPE_Q6_K.index), 'q6_K');
      expect(NativeEngineV2Mappings.weightType(SDType.SD_TYPE_Q8_0.index), 'q8_0');
      expect(NativeEngineV2Mappings.weightType(999), 'auto');
    });
  });
}
