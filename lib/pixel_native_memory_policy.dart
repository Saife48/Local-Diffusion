/// Internal policy for reducing peak Vulkan component allocations on Pixel devices.
/// Memory placement policy for the legacy native engine on Pixel Edition.
///
/// This only changes component placement when Vulkan is the backend actually
/// loaded in the worker isolate. The primary diffusion graph remains on Vulkan.
class PixelNativeMemoryPolicy {
  const PixelNativeMemoryPolicy({
    required this.vaeTiling,
    required this.keepClipOnCpu,
    required this.keepControlNetOnCpu,
    required this.keepVaeOnCpu,
  });

  final bool vaeTiling;
  final bool keepClipOnCpu;
  final bool keepControlNetOnCpu;
  final bool keepVaeOnCpu;

  factory PixelNativeMemoryPolicy.resolve({
    required String backend,
    required bool vulkanMemorySaver,
    required bool manualVaeTiling,
    required bool hasControlNet,
  }) {
    final safeVulkanMode =
        backend.trim().toLowerCase() == 'vulkan' && vulkanMemorySaver;

    return PixelNativeMemoryPolicy(
      vaeTiling: manualVaeTiling || safeVulkanMode,
      keepClipOnCpu: safeVulkanMode,
      keepControlNetOnCpu: safeVulkanMode && hasControlNet,
      keepVaeOnCpu: safeVulkanMode,
    );
  }
}
