import 'ffi_bindings.dart';

/// Explicit conversion between the Pixel Edition UI enums and the pinned
/// stable-diffusion.cpp V2 string options. Never rely on enum ordinals.
class NativeEngineV2Mappings {
  static String weightType(int index) {
    if (index < 0 || index >= SDType.values.length) return 'auto';
    final type = SDType.values[index];
    if (type == SDType.NONE) return 'auto';
    return type.displayName.toLowerCase().replaceFirst('_k', '_K');
  }

  static const List<String> _samplers = <String>[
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

  static String sampler(int index) {
    if (index < 0 || index >= _samplers.length) {
      throw RangeError.index(index, _samplers, 'sampler');
    }
    return _samplers[index];
  }

  static String? scheduler(int index) {
    if (index < 0 || index >= Schedule.values.length) return null;
    switch (Schedule.values[index]) {
      case Schedule.DEFAULT:
        return null;
      case Schedule.DISCRETE:
        return 'discrete';
      case Schedule.KARRAS:
        return 'karras';
      case Schedule.EXPONENTIAL:
        return 'exponential';
      case Schedule.AYS:
        return 'ays';
      case Schedule.GITS:
        return 'gits';
    }
  }
}
