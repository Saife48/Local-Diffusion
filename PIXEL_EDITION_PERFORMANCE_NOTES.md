# Pixel Edition performance and device-tuning notes

## Current scope

Pixel Edition targets the Google Pixel 7 Pro (Tensor G2, 12 GB RAM, Mali-G710 MP7). The application currently ships prebuilt ARM64 native inference libraries. This repository does not contain the Stable Diffusion C/C++ engine source used to compile those libraries, so Flutter-side changes cannot safely rebuild its CPU kernels or add native GPU features.

## CPU worker profiles

The app now exposes three optional app-level worker-count profiles:

- **Cool & Quiet:** up to 4 inference workers.
- **Balanced:** up to 6 inference workers.
- **Max throughput:** all cores reported by the native engine.

The previous code multiplied the native physical-core count by two in several model-loading paths. That may oversubscribe a phone CPU. The new policy uses the reported core count as the upper bound and applies the selected profile consistently to text-to-image, img2img-family modes, and the upscaler.

These profiles are starting points, not benchmark claims. Tensor G2 is heterogeneous; a worker count does not guarantee that workers run on the fastest cores. The app does not change CPU affinity, frequencies, voltage, governors, or kernel parameters.

## GPU status

CPU, Vulkan, and OpenCL libraries are present in the ARM64 app package. A library being present or loadable is not proof of successful Mali-G710 inference acceleration. Vulkan/OpenCL require real-device compatibility and performance tests with the same model, prompt, dimensions, steps, sampler, seed, and thermal starting condition.

Until such tests are performed, CPU remains the baseline. Do not interpret a backend label as a measured speed improvement.

## Experimental native engine refresh

The original Local Diffusion repository last changed its bundled ARM64 `libstable-diffusion.so` in Git history on 2025-04-05. The app repository does not record the exact upstream source commit used to produce that binary, so the shipped library cannot be reliably recreated from source yet.

Current upstream stable-diffusion.cpp has moved to an opaque-options and tensor-results C API. The app's existing Dart FFI still expects the older `new_sd_ctx`, `txt2img`, `img2img` and `sd_image_t` interface. A current upstream library is therefore not ABI-compatible with the installed app. Do not replace the existing libraries until a new FFI adapter or compatibility layer has been implemented and reviewed.

A manual-only GitHub Actions workflow builds experimental Android ARM64 CPU and Vulkan variants from stable-diffusion.cpp commit `400a53052b71177602590abfb33f8a39829d7d0a`. The Android build enables GGML CPU runtime variants, dynamic CPU backends and KleidiAI ARM kernels, while disabling OpenMP and keeping the GGML native thread pool. OpenCL is excluded because upstream documents its current OpenCL path as Adreno-only.

The native workflow creates diagnostic artifacts only. It does not modify `jniLibs`, build an APK, or change the app's active engine. The Vulkan build is not yet verified on Mali-G710. Compiler/kernel options being enabled is not evidence of a real speed improvement; runtime dispatch, Vulkan feature support, image correctness, memory usage and thermals all need validation on the Pixel 7 Pro.

The acceptance targets are under 10 minutes at 896×960 and 3–4 minutes around 600×600 at 10–15 steps. These remain goals until measured on-device with repeatable tests.

## What still needs device testing

1. Compare 4, 6, and all detected worker counts with the same SD 1.5 model and fixed generation settings.
2. Record generation time, steps per second, peak RAM, CPU frequency/usage, and thermal readings.
3. Repeat each run after cooling the device to reduce thermal carry-over.
4. Test Vulkan and OpenCL separately, verify that the active backend did not silently fall back, and compare image correctness as well as speed.
5. Validate MEGA login, upload, retry, and restore on-device. A successful APK build only verifies compilation and packaging.

No performance improvement should be claimed until these tests are recorded.

## Sequential image variants

Text-to-Image now has an optional 1–4 variant queue. It sends one normal single-image request at a time to the already-loaded model, waits for the result to be saved, then starts the next request. For a fixed seed, subsequent variants use seed + 1; seed -1 asks the native engine for a fresh random seed each time. This is a usability feature, not a per-image speedup. It avoids native multi-image output handling because the current Dart FFI path reads and frees only one returned SDImage structure.

## Per-model CPU worker overrides

Pixel Edition can save a worker-count override keyed by the exact model filename (case-insensitive). Text-to-Image, Img2Img-family processors and the upscaler resolve the override when a model is loaded. Models without an override use the global Cool & Quiet, Balanced or Max throughput profile. An override only changes the native inference worker count; it does not bind workers to Tensor G2 CPU clusters or alter system-level scheduling. The best value for each model remains unmeasured until the user chooses to test it on-device.

## Generation history and reproducibility

Local generation history now retains the model filename, positive and negative prompts, sampler, seed, resolution, steps, CFG, guidance and clip skip when available. Users can copy the main prompt, negative prompt, or a complete text recipe from the history detail screen. Existing records without these optional fields continue to load with empty or unavailable values.

## Custom prompt snippets

Users can explicitly save up to 100 named local prompt fragments, each assigned to the positive or negative prompt field. Snippets are stored in app-private storage and are not sent to a network or cloud backup. Applying a snippet appends it to current text and avoids duplicating the exact same phrase.


## User-reported CPU/Vulkan observation — 2026-12-28

The device owner reports an informal comparison on the Pixel 7 Pro using the same model, prompt/settings and resolution:
- Legacy CPU backend: approximately 120 seconds per sampling step.
- Legacy Vulkan backend: approximately 50 seconds per sampling step.
- Third backend option (likely OpenCL): model loading crashes; the exact backend label has not yet been confirmed.

This corresponds to roughly 2.4× lower reported step time for Vulkan (120 / 50), but it is an informal user observation, not a controlled benchmark. The exact model, quantization, temperature, clock state, repeat count and backend identity should be captured before publishing it as a performance result. It is a strong reason to prioritise Vulkan validation on Mali-G710, while keeping CPU as a known-good fallback and excluding OpenCL from the initial V2 build until compatibility is demonstrated.


## Native Engine V2 adapter coverage

The isolated V2 Dart adapter now passes Flutter static analysis for:
- Text-to-Image option mapping, CPU/Vulkan device selection, context preload and step/stage progress.
- Optional UCache/Spectrum/other upstream inference-cache settings; all remain disabled unless explicitly supplied.
- RGB Img2Img inputs, one-channel grayscale Inpainting masks, and padded-image Outpainting masks.
- RGB ControlNet input tensors with explicit control type.
- Typed LoRA descriptors and textual-inversion embedding descriptors.
- Copying native output tensor bytes to Dart-owned memory before releasing the result.

This is adapter/static-analysis coverage only. It is not yet wired into the app, not loaded with an actual model, and not exercised on the Pixel. Native Vulkan/CPU artifacts have not yet passed final packaging checks.


## V2 standalone upscaler adapter

The isolated V2 Dart adapter now contains a separate upscaler context using the pinned `sd_upscaler_create` / `sd_upscale` API. It accepts an RGB U8 input tensor, uses the selected CPU/Vulkan device, and records the actual native scale. This has passed Flutter static analysis, but has not been loaded with an upscaler model or tested on the Pixel.


## 2026-12-29 — CPU worker limit correction

The settings page previously used the legacy native `get_num_physical_cores()` result as its primary limit, clamped by the Dart runtime count. The app now prefers the current process CPU mask from `/proc/self/status` (`Cpus_allowed_list`), then the sysfs online-CPU list, then the runtime and native fallbacks. This distinguishes CPUs allowed to the app from a native physical-core estimate. The settings page displays the diagnostics separately. The mask is read-only; no affinity or kernel settings are changed.

This corrects worker-count reporting only. It is not a performance claim. CPU worker-count choices still require same-model, same-settings on-device benchmarks, and CPU worker count does not directly indicate Mali GPU utilization.


## 2026-12-29 — Live preview and upscaler backend integration

Native V2 exposes intermediate denoised preview frames through its synchronous generation-progress callback. The experimental adapter now requests the `proj` preview mode every four sampling steps and copies the borrowed U8 preview tensor inside the callback before forwarding it to Flutter. Projection previews are approximate intermediates, not the final VAE-decoded image; unsupported model families may provide progress without a frame. The setting is optional and enabled by default. Legacy engines still expose step progress only.

The previous standalone upscaler isolate unconditionally called `FFIBindings.initializeBindings('CPU')`, so the page never used Vulkan. The experimental page now routes to the selected V2 backend, retaining Legacy CPU as the legacy-app path. The V2 API loads the model's actual scale and applies 128-pixel tiling by default. The native API supports ESRGAN RGB `.pth` models, but the actual model must still be recognized by the engine. No improvement in speed or perceptual quality is claimed until measured on-device with a known model and identical inputs.
