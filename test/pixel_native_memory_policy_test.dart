import 'package:flutter_test/flutter_test.dart';

import 'package:local_diffusion/pixel_native_memory_policy.dart';
import 'package:local_diffusion/native_engine_v2_memory_profile.dart';

void main() {
  group('PixelNativeMemoryPolicy', () {
    test('does not alter CPU backend placement', () {
      final policy = PixelNativeMemoryPolicy.resolve(
        backend: 'CPU',
        vulkanMemorySaver: true,
        manualVaeTiling: false,
        hasControlNet: true,
      );

      expect(policy.vaeTiling, isFalse);
      expect(policy.keepClipOnCpu, isFalse);
      expect(policy.keepControlNetOnCpu, isFalse);
      expect(policy.keepVaeOnCpu, isFalse);
    });

    test('uses component CPU offload and VAE tiling for Vulkan', () {
      final policy = PixelNativeMemoryPolicy.resolve(
        backend: 'Vulkan',
        vulkanMemorySaver: true,
        manualVaeTiling: false,
        hasControlNet: false,
      );

      expect(policy.vaeTiling, isTrue);
      expect(policy.keepClipOnCpu, isTrue);
      expect(policy.keepControlNetOnCpu, isFalse);
      expect(policy.keepVaeOnCpu, isTrue);
    });

    test('only offloads ControlNet when one is configured', () {
      final policy = PixelNativeMemoryPolicy.resolve(
        backend: 'Vulkan',
        vulkanMemorySaver: true,
        manualVaeTiling: false,
        hasControlNet: true,
      );

      expect(policy.keepControlNetOnCpu, isTrue);
    });

    test('preserves manual VAE tiling when memory saver is disabled', () {
      final policy = PixelNativeMemoryPolicy.resolve(
        backend: 'CPU',
        vulkanMemorySaver: false,
        manualVaeTiling: true,
        hasControlNet: false,
      );

      expect(policy.vaeTiling, isTrue);
      expect(policy.keepClipOnCpu, isFalse);
      expect(policy.keepVaeOnCpu, isFalse);
    });

    test('disabled Vulkan memory saver preserves original placement', () {
      final policy = PixelNativeMemoryPolicy.resolve(
        backend: 'Vulkan',
        vulkanMemorySaver: false,
        manualVaeTiling: false,
        hasControlNet: true,
      );

      expect(policy.vaeTiling, isFalse);
      expect(policy.keepClipOnCpu, isFalse);
      expect(policy.keepControlNetOnCpu, isFalse);
      expect(policy.keepVaeOnCpu, isFalse);
    });
  });

  group('NativeEngineV2MemoryProfile', () {
    test('activates memory controls only on Vulkan', () {
      final profile = NativeEngineV2MemoryProfile.resolve(
        backend: 'Vulkan0',
        enabled: true,
        directVaeConvolution: false,
      );

      expect(profile.forceVaeTiling, isTrue);
      expect(profile.useFlashAttention, isTrue);
      expect(profile.segmentedComputeMode, 'auto');
      expect(profile.useLiveVramBudget, isTrue);
      expect(profile.useDirectVaeConvolution, isFalse);
    });

    test('does not alter CPU backend behavior', () {
      final profile = NativeEngineV2MemoryProfile.resolve(
        backend: 'CPU',
        enabled: true,
        directVaeConvolution: true,
      );

      expect(profile.forceVaeTiling, isFalse);
      expect(profile.useFlashAttention, isFalse);
      expect(profile.segmentedComputeMode, isNull);
      expect(profile.useLiveVramBudget, isFalse);
      expect(profile.useDirectVaeConvolution, isFalse);
    });

    test('keeps direct VAE convolution opt-in', () {
      final profile = NativeEngineV2MemoryProfile.resolve(
        backend: 'Vulkan0',
        enabled: true,
        directVaeConvolution: true,
      );

      expect(profile.useDirectVaeConvolution, isTrue);
    });

    test('respects a disabled Vulkan memory profile', () {
      final profile = NativeEngineV2MemoryProfile.resolve(
        backend: 'Vulkan0',
        enabled: false,
        directVaeConvolution: true,
      );

      expect(profile.forceVaeTiling, isFalse);
      expect(profile.useFlashAttention, isFalse);
      expect(profile.segmentedComputeMode, isNull);
      expect(profile.useLiveVramBudget, isFalse);
      expect(profile.useDirectVaeConvolution, isFalse);
    });
  });

}
