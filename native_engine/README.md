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

- Android NDK 27.1.12297006 and API 24.
- Release C/C++ shared libraries.
- GGML runtime CPU variants with dynamic backend loading.
- KleidiAI ARM kernels enabled as an optimization candidate.
- OpenMP disabled; GGML's native thread pool remains enabled.
- A separate Vulkan build for exploratory Mali-G710 compatibility testing.

OpenCL is deliberately excluded because upstream documents its current OpenCL implementation as Adreno-only. The Vulkan artifact is experimental: compilation does not prove that the Pixel 7 Pro driver supports every Vulkan operation or that GPU inference is faster than CPU.

KleidiAI being enabled also does not prove that every kernel is selected at runtime or faster on the Pixel. Runtime dispatch and actual device performance must be tested.

## Run the experiment

The **Pixel Edition native engine builds** workflow is triggered automatically only when its build recipe or native patch files change (and it also supports manual dispatch). It uploads one artifact containing separate `cpu/` and `vulkan/` folders.

These are diagnostic native libraries, **not APKs and not drop-in replacements**. The latest Android API 28 build has linked the CPU variant once, but the packaging validation initially failed on a missing `$ORIGIN` runpath. A corrected run is in progress; no native artifact has passed all checks yet. Each folder includes the shared libraries, matching public C header, license notices, exported-symbol list, ELF/dependency information, build metadata and SHA-256 checksums.

## Integration sequence

1. Port the Dart FFI boundary to the opaque-options/tensor-results API, or build a compatibility adapter.
2. Preserve text-to-image, Img2Img, Inpainting, Outpainting, ControlNet, Scribble, PhotoMaker, upscaling, callbacks and memory ownership. The isolated adapter now covers T2I, Img2Img, Inpainting, Outpainting, tensor-based ControlNet inputs, typed LoRA/embedding descriptors, and the standalone upscaler API; runtime parity and PhotoMaker/SLG DGL support remain unfinished.
3. Add backend self-identification and runtime capability reporting.
4. Validate the new native API and build the Flutter APK only after source-level checks pass.
5. Compare the original CPU engine, new CPU/KleidiAI build and Vulkan on the same Pixel 7 Pro model, seed, sampler, dimensions and starting thermal state.

The performance acceptance targets are under 10 minutes at 896×960 and 3–4 minutes around 600×600 at 10–15 steps. These are targets, not measured results. No speed improvement should be claimed until repeatable measurements are recorded on the actual device.


## Development workflow separation

- **Pixel Edition V2 Dart FFI validation** runs automatically when `lib/native_engine_v2_bindings.dart` changes. It formats and analyzes only the isolated V2 adapter.
- **Pixel Edition native engine builds** runs automatically only when its build recipe or a native patch changes (and also supports manual dispatch). It builds the pinned Android ARM64 CPU and Vulkan variants for Android API 28+ and caches their CMake build trees for repeat runs.
- Neither workflow replaces the libraries in the production APK. Integration and APK packaging remain separate until the FFI and mode-parity checks are complete.


## Android API compatibility

The experimental V2 native libraries are built for Android API 28 (Android 9) or newer because upstream's FFmpeg process helper uses `posix_spawn`, which the Android NDK exposes only when targeting API 28+. The existing Flutter APK minimum SDK is not raised. Pixel Edition must check the device API before loading V2; on older Android versions, keep using the legacy engine.
