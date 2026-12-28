# Pixel Edition native engine experiments

This directory documents a reproducible build pipeline for a **separate experimental native inference engine**. It does not replace the engine currently bundled in the app.

## Why this is separate

The original Local Diffusion repository contains prebuilt ARM64 native libraries but no corresponding stable-diffusion.cpp source tree or native build recipe. Its Git history records the last update to the bundled ARM64 `libstable-diffusion.so` on 2025-04-05. The exact upstream source commit used for that binary is not recorded in this app repository.

The current app's Dart FFI expects the legacy C API:

- `new_sd_ctx` / `free_sd_ctx`
- `txt2img` / `img2img`
- legacy `sd_image_t` result buffers
- legacy upscaler and Canny entry points

Current upstream stable-diffusion.cpp has moved to an opaque-options and tensor-results C API. This is a breaking API change: the old constructors and image-generation functions have been removed. The new libraries **cannot be dropped into the existing app** without a new FFI implementation or a carefully tested C compatibility adapter.

## Experimental build

The manual GitHub Actions workflow builds Android `arm64-v8a` CPU and Vulkan variants from pinned upstream commit:

`400a53052b71177602590abfb33f8a39829d7d0a`

The build uses:

- Android NDK 27.1.12297006 and Android API 28 (the V2 library's minimum).
- Release C/C++ shared libraries.
- GGML runtime CPU variants with dynamic backend loading.
- KleidiAI ARM kernels enabled as an optimization candidate.
- OpenMP disabled; GGML's native thread pool remains enabled.
- A separate Vulkan build for exploratory Mali-G710 compatibility testing.

OpenCL is deliberately excluded because upstream documents its current OpenCL implementation as Adreno-only. The Vulkan artifact is experimental: compilation does not prove that the Pixel 7 Pro driver supports every Vulkan operation or that GPU inference is faster than CPU.

KleidiAI being enabled also does not prove that every kernel is selected at runtime or faster on the Pixel. Runtime dispatch and actual device performance must be tested.

## Run the experiment

The **Pixel Edition native engine builds** workflow serves the stable development branch; V2 experimental native builds run separately from `.github/workflows/pixel-v2-native-engine.yml`. Both compile the pinned Android ARM64 CPU and Vulkan variants, but only the experimental app release workflow stages V2 libraries into a side-by-side APK.

The December 28, 2026 native builds #13 and #14 completed successfully on `pixel-edition`; both CPU/KleidiAI and Vulkan ARM64 variants compiled and passed ABI/export/SONAME/`$ORIGIN` runpath checks. Build #15 is validating the experimental branch after its separate CI wiring. Native workflow artifacts are diagnostic shared-library bundles, **not installable APKs**. They have not yet been loaded or benchmarked on the Pixel 7 Pro. Each backend folder includes shared libraries, the public C header, license notices, exported-symbol information, ELF/dependency data, build metadata and SHA-256 checksums.



## Tensor G2 and Mali-G710 tuning notes

### CPU build

The Pixel 7 Pro's Tensor G2 is heterogeneous (2 Cortex-X1 + 2 Cortex-A78 + 4 Cortex-A55). This build deliberately uses GGML's multi-variant ARM backend with runtime feature dispatch plus KleidiAI, rather than a global `-mcpu=cortex-a78` or SME-specific target. That keeps instruction selection gated by the features the runtime reports and avoids assuming every schedulable core supports the same optional instructions. KleidiAI being compiled in is not proof that a particular kernel is selected; the model, tensor shape and runtime feature set decide that. CPU thread counts and scheduling still need same-device benchmarks.

### Vulkan build

The Vulkan backend queries device properties and supported features at runtime. Optional paths such as FP16, integer dot product and subgroup operations are gated by the reported extension/feature support; the Pixel's exact driver capabilities must be collected on-device. No Mali subgroup size, workgroup size, shader extension or clock is hardcoded in this project.

The V2 Vulkan memory profile now requests:

- `attn_type=auto,diffusion=flash`: let the engine use its flash-attention path where supported, with its supported fallback behavior.
- `max_vram=0`: use the backend's current free-memory estimate instead of assuming the whole reported heap is available. This can also cause more CPU-side residency when headroom is low.
- `segmented_compute=auto`: preserve the engine's memory-aware default rather than forcing per-segment GPU submissions. Forced segmentation can be slower when a monolithic graph already fits.
- VAE tiling remains enabled for the current memory-saver profile. It reduces VAE peak memory but may add time; direct VAE convolution remains opt-in.

The isolated FFI exposes `sd_device_memory` and `sd_get_system_info` for diagnostics. Backend memory values may be estimates when Vulkan does not expose `VK_EXT_memory_budget`; they are not GPU utilization counters. The V2 adapter currently registers only the synchronous per-context progress callback. It deliberately does **not** register `sd_set_log_callback`: the current Dart `Pointer.fromFunction` bridge must not be invoked on the native output thread. Model-load and generation failures use the V2 status and `sd_get_last_error` APIs. A safe copied log-callback bridge can be added later without risking borrowed C-string lifetime or cross-thread callback failures.

### What “95% utilization” means

We do not force a 95% utilization target. A Mali GPU can report active cycles while stalled on external memory, and DVFS can keep a highly utilized GPU at a lower clock. Meaningful optimization must pair Mali queue/compute activity with GPU frequency, memory pressure, thermal state and end-to-end step time. The current app can read GPU frequency where Android exposes it, but it does not yet have Arm Streamline hardware-counter integration.

### Pixel acceptance test

Before claiming a performance gain, test on the actual Pixel with the same model file/quantization, prompt, seed, sampler, CFG, step count and output size. Start from a cooled device, repeat each case, and record model-load time separately from steady-state step time. Compare CPU thread counts (for example 2/4/6/8) and the V2 Vulkan memory/attention settings without changing clocks, affinity or kernel policy. Record step time, total time, CPU per-core use/frequency, GPU frequency/counters where available, RAM, Vulkan free/total memory and thermal-zone readings. A lower step time with stable output and no crash is the acceptance criterion—not an arbitrary utilization percentage.

## Integration sequence

1. Port the Dart FFI boundary to the opaque-options/tensor-results API, or build a compatibility adapter.
2. Preserve text-to-image, Img2Img, Inpainting, Outpainting, ControlNet, Scribble, PhotoMaker, upscaling, callbacks and memory ownership. The first experimental app integration routes Text-to-Image through V2 behind an explicit backend choice. All editing/conditioning modes remain on the legacy engine until parity and runtime validation are complete; unsupported model components trigger a Legacy CPU fallback.
3. Add backend self-identification and runtime capability reporting.
4. Validate the new native API and build the Flutter APK only after source-level checks pass.
5. Compare the original CPU engine, new CPU/KleidiAI build and Vulkan on the same Pixel 7 Pro model, seed, sampler, dimensions and starting thermal state.

The performance acceptance targets are under 10 minutes at 896×960 and 3–4 minutes around 600×600 at 10–15 steps. These are targets, not measured results. No speed improvement should be claimed until repeatable measurements are recorded on the actual device.


## Development workflow separation

- **Pixel Edition V2 Dart FFI validation** runs on both `pixel-edition` and `pixel-v2-experimental` when `lib/native_engine_v2_bindings.dart` changes. It formats and analyzes only the isolated V2 adapter.
- **Pixel Edition native engine builds** runs on both development branches when its build recipe or a native patch changes (and also supports manual dispatch). Concurrency is isolated by branch so one branch's build cannot cancel the other. It builds the pinned Android ARM64 CPU and Vulkan variants for Android API 28+.
- The experimental APK workflow reuses the native build, stages only the V2 Vulkan build's libraries and verifies that the legacy CPU/Vulkan/OpenCL libraries remain present. This workflow is manual and has not produced an experimental APK yet.


## Android API compatibility

The experimental V2 native libraries are built for Android API 28 (Android 9) or newer because upstream's FFmpeg process helper uses `posix_spawn`, which the Android NDK exposes only when targeting API 28+. The existing Flutter APK minimum SDK is not raised. Pixel Edition must check the device API before loading V2; on older Android versions, keep using the legacy engine.
