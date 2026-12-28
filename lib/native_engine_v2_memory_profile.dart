/// Conservative, Vulkan-only memory controls for the experimental V2 engine.
///
/// Flash attention and segmented compute are supported by the pinned upstream
/// C API. VAE direct convolution stays opt-in because driver/model combinations
/// can differ; it must be benchmarked and visually checked on the target Mali GPU.
class NativeEngineV2MemoryProfile {
  const NativeEngineV2MemoryProfile({
    required this.forceVaeTiling,
    required this.useFlashAttention,
    required this.useSegmentedCompute,
    required this.useDirectVaeConvolution,
  });

  final bool forceVaeTiling;
  final bool useFlashAttention;
  final bool useSegmentedCompute;
  final bool useDirectVaeConvolution;

  factory NativeEngineV2MemoryProfile.resolve({
    required String backend,
    required bool enabled,
    required bool directVaeConvolution,
  }) {
    final active = enabled && backend.trim().toLowerCase().startsWith('vulkan');
    return NativeEngineV2MemoryProfile(
      forceVaeTiling: active,
      useFlashAttention: active,
      useSegmentedCompute: active,
      useDirectVaeConvolution: active && directVaeConvolution,
    );
  }
}
