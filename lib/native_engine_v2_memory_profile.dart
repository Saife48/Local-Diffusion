/// Conservative, Vulkan-only memory controls for the experimental V2 engine.
///
/// Flash attention is requested through upstream's automatic selector. VAE
/// tiling reduces decoder/encoder peak memory but may add work. Direct VAE
/// convolution stays opt-in because it must be checked against the target driver.
class NativeEngineV2MemoryProfile {
  const NativeEngineV2MemoryProfile({
    required this.forceVaeTiling,
    required this.useFlashAttention,
    required this.segmentedComputeMode,
    required this.useLiveVramBudget,
    required this.useDirectVaeConvolution,
  });

  final bool forceVaeTiling;
  final bool useFlashAttention;

  /// null means do not override the native default. Vulkan uses "auto", not
  /// forced segmentation, so the planner can choose based on memory/workload.
  final String? segmentedComputeMode;

  /// Requests the engine's live free-memory budget (max_vram = 0) on Vulkan.
  final bool useLiveVramBudget;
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
      segmentedComputeMode: active ? 'auto' : null,
      useLiveVramBudget: active,
      useDirectVaeConvolution: active && directVaeConvolution,
    );
  }
}