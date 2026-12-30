## V1.5.9 — inference-route and NNAPI offload diagnostics (2026-12-30)

- Every image-generation attempt now logs the actual inference route: Native V2 or Legacy backend. Legacy generations explicitly state that the Tensor G2 NNAPI SiLU experiment did not run.
- V2 NNAPI statistics are reset before request validation and emitted on both successful and failed generation attempts, preventing missing reports when V2 rejects a request or native inference throws.
- Expanded the native report with kernel registration attempts/successes/failures, Edge TPU lookup/found/missing counts, CPU fallback time, NNAPI compute time and total custom-kernel time.
- These are diagnostic changes only. They do not claim or assume an end-to-end speed improvement.

## V1.5.7 — Tensor G2 workload scaling and GroupNorm isolation (2026-12-29)

- Expanded the NNAPI diffusion-block suite with larger Stable Diffusion 1.x-like residual/SiLU feature tensors (1×64×64×320), medium/large batched matrix multiplications, and medium/large scaled dot-product attention graphs.
- Added isolated GroupNorm primitive probes: rank-3/rank-4 MEAN reductions, rank-4 same-shape and broadcast SUB/MUL, and RSQRT. This distinguishes reduction support from shape/broadcast limitations in the composite GroupNorm graph.
- Improved numerical comparison: reports bitwise hash equality separately from numerical equality after FP16 decoding, finite comparison count, and differing FP16 bit patterns. This clarifies earlier reports where hashes differed despite zero numerical error.
- All TPU and CPU-reference tests remain separately compiled to one explicit NNAPI device; unsupported complete graphs are not partially executed or counted as TPU success.
- On-device results are pending. Larger synthetic workloads are scaling probes, not proof of end-to-end diffusion speed.

## V1.5.6 — Tensor G2 diffusion-block probe (2026-12-29)

- Added a second native NNAPI suite to the independent `pixel-mali-g710-experimental` app; stable V1.4.x and V2 Experimental remain untouched.
- Added explicitly selected FP16 graph tests for residual addition, SiLU (LOGISTIC + MUL), grouped normalization (MEAN/SUB/MUL/RSQRT + affine), batched matrix multiplication and scaled dot-product self-attention (BATCH_MATMUL + SOFTMAX + BATCH_MATMUL).
- The suite queries support per operation, then compiles each complete graph for `google-edgetpu` alone and separately for `nnapi-reference`. It does not allow CPU fallback to count as TPU execution.
- Reports per-operation support flags, compile/execute statuses, timings, finite/nonzero output counts, output hashes and TPU-versus-CPU numerical error where both runs succeed.
- These are representative FP16 micrographs, not a full Stable Diffusion UNet. On-device results are pending; no diffusion compatibility or speed claim is made yet.

## V1.5.5 Mali TPU probe (2026-12-29)

- Added a separate `pixel-mali-g710-experimental` diagnostic app package, `com.saife48.localdiffusion.pixelized.mali`, with its own native NNAPI probe. It installs independently and does not replace stable V1.4.x or V2 Experimental.
- Device report from a Pixel 7 Pro / Tensor G2 confirms Android exposes `google-edgetpu` as an NNAPI `ACCELERATOR` (driver 2.0, feature-level code 1000008 / NNAPI Feature Level 8). The separate `nnapi-reference` device is the CPU reference.
- Added a manual on-device INT8-signed and FP16 Conv2D test. It checks operation support, compiles explicitly for one NNAPI device at a time, and records execution latency/output checksums. The TPU test excludes the CPU reference to prevent a CPU fallback from being counted as TPU execution.
- Benchmark APK build and on-device timings are pending. Device enumeration is evidence that the TPU is exposed to apps, not proof that Stable Diffusion operations are supported or accelerated.
- Mali devfreq, thermal-zone, memory PSI and zRAM reads were unavailable to the app under the current Android permission context; no root/system settings are modified.

## V1.5.0 Experimental (2026-12-28)

- Added the separate `pixel-v2-experimental` app package so it can coexist with stable V1.4.0; stable branch and package identity remain unchanged.
- Added an experimental V2 Vulkan/CPU Text-to-Image route behind an explicit backend selector. Existing Img2Img, Inpainting, Outpainting, ControlNet editing, PhotoMaker/reference conditioning, Scribble and Upscaling continue using the legacy engine.
- Added Android API-level gating, V2 library-open/model-load fallback to Legacy CPU, and V2 Vulkan-to-V2 CPU retry.
- Added explicit legacy-to-V2 sampler, scheduler and GGUF quantization mappings plus unit tests.
- Added V2 image buffer conversion tests and a dedicated experimental gallery album.
- Deferred V2 native log callback registration until a thread-safe Dart/native relay is available; progress callbacks and synchronous native error retrieval remain enabled.
- Added a V2-specific MEGA backup filename prefix to avoid collisions with stable app uploads.
- Added an experimental APK workflow that automatically builds on relevant changes to `pixel-v2-experimental` and can be manually dispatched; it verifies package ID, signature, native library staging and retention of legacy CPU/Vulkan/OpenCL libraries.
- Native V2 library loading and inference have not yet been tested on the Pixel 7 Pro; no performance improvement is claimed.
## V1.4.0 — development version, not yet packaged

The `pixel-edition` branch is now targeting V1.4.0 (Android versionCode 6). The V1.3.0 APK remains the previous installable release; V1.4.0 is only a source version until the planned bulk build is run. These changes have not been compiled into an APK or device-tested yet.

### Appearance and device controls
- Added Dark, Light and Follow System theme modes.
- Added Slate, Blue, Cyan, Violet, Emerald, Rose and Amber accent palettes, plus an optional true-black AMOLED background.
- Added Cool & Quiet, Balanced and Max Throughput CPU worker profiles, shared across Text-to-Image, the Img2Img family and the upscaler.
- Removed the remaining `getCores() × 2` assumptions. The app now uses the native core count as its upper bound instead of automatically doubling it.
- Added a truthful backend status: when Vulkan or OpenCL library loading falls back to CPU, the UI reports the backend that actually loaded and surfaces the fallback error.
- Added persistent per-model CPU worker overrides. Model filenames are matched case-insensitively, with the global CPU profile used for models without an override. The setting is shared by Text-to-Image, Img2Img-family modes and the upscaler.
- Added the Pixel Edition Settings entry to all generation-mode drawers and the upscaler.

### Vulkan memory management
- The isolated V2 engine now has a Vulkan-only profile that enables VAE tiling, requests diffusion flash attention, and enables segmented compute when the pinned engine can build a valid plan. These controls are not wired into production yet and remain unverified on Mali-G710.
- Direct VAE convolution is available as a separate opt-in because some Vulkan driver/model combinations can behave differently; it needs on-device visual and stability checks before being enabled by default.
- Text-to-Image now loads only the VAE decoder; it never encodes an input image, so the unused VAE encoder is not resident. Img2Img and Inpainting keep the encoder enabled because they must encode the source image.
- Added an optional, persistent Vulkan Memory Saver profile, enabled by default. It only applies when Vulkan is the backend actually loaded in the inference isolate.
- In that profile, CLIP and VAE components are kept on CPU, ControlNet is kept on CPU when configured, and VAE tiling is enabled automatically. The main diffusion graph remains on Vulkan; this is intended to reduce component/VAE allocation peaks, not to guarantee that high-resolution denoising will fit or that the UI will remain perfectly smooth.
- CPU backend behavior is unchanged. The profile can be disabled in Pixel Edition Settings; changes apply after reloading the model.

### Image-generation workflow
- Added optional Inpainting mask feathering (0–24 output pixels). The app applies a Gaussian blur to the final cropped/resized and optionally inverted mask immediately before generation; radius 0 preserves the original mask. Processing runs on a background Dart isolate, and feather radius is saved in Inpainting presets.
- Added reusable, mode-specific generation presets to Text-to-Image, Img2Img, Inpainting, Outpainting, Scribble-to-Image and PhotoMaker. Each mode has its own preset list, so identically named presets cannot overwrite another mode's settings.
- Presets capture sampler, CFG, steps, seed, advanced sampling values and relevant mode-specific controls (such as denoising strength, Outpainting padding, or PhotoMaker style strength). Prompts, input images, masks and model files are not stored; loading a preset never changes the active model.
- Added a sequential Text-to-Image variant queue for 1–4 images. Each image is generated and saved one at a time while reusing the loaded model. Fixed seeds increment for each variant; seed `-1` requests a new random seed per image.
- Added local Prompt Tools to all six generation modes. Style phrases and common negative-prompt starters append to existing text; they do not overwrite it and use no network service.
- Added a private custom prompt snippet library: save named positive- or negative-prompt fragments, append them in any generation mode, and delete them when no longer needed.

- Added a manual-only experimental Android ARM64 native-engine build workflow for upstream stable-diffusion.cpp CPU/KleidiAI and Vulkan variants. These artifacts use a newer opaque-options/tensor-results C API and are not compatible with the app's current legacy FFI; no native library has been replaced and no APK was built.
- Added a native FFI migration plan documenting direct feature parity, DGL-only legacy features, tensor/result ownership, callbacks and required regression tests.
- Successfully built the isolated Android ARM64 CPU/KleidiAI and Vulkan V2 native libraries in GitHub Actions run #13 on December 28, 2026. Both passed the workflow's ABI, expected-symbol, SONAME and `$ORIGIN` runpath checks. The artifact is [Pixel-Native-Engines-arm64](https://github.com/Saife48/Local-Diffusion/actions/runs/52298798273/artifacts/18053486490). These are experimental libraries, not an APK or production replacement; no Pixel runtime or performance test has been performed.
- Updated V2 Vulkan memory policy to request current free-memory budgeting (`max_vram=0`) and retain upstream memory-aware segmentation (`segmented_compute=auto`) rather than force segmentation. Flash attention stays on automatic capability selection, VAE tiling remains in the memory-saver profile, and direct VAE convolution remains opt-in.
- Added isolated native diagnostics for backend system information and per-device free/total memory through `sd_get_system_info` and `sd_device_memory`. Static validation is required before any runtime integration.
- CPU build uses GGML ARM runtime variants and KleidiAI instead of a single Cortex-A78-only target. Runtime feature dispatch and Android scheduling are preserved; CPU thread-count sweeps remain pending on the Pixel.

### Validation still required
- These unreleased changes have not been compiled or run on the Pixel 7 Pro.
- CPU worker profiles are unbenchmarked starting points, not proven fastest settings. They change the inference worker count only; they do not pin CPU affinity, change clocks, governors, voltage or kernel parameters.
- The packaged Vulkan/OpenCL libraries are not proof of Mali-G710 acceleration. Same-model, same-settings device benchmarks and fallback checks are still required.
- The repository contains prebuilt Stable Diffusion native libraries but not the underlying engine source used to rebuild their kernels. Native Tensor G2/Cortex-specific optimization therefore remains incomplete.
- MEGA runtime login, upload, retry and restore remain unverified. The MEGA developer app key has not been configured as the `MEGA_APP_KEY` Actions secret.
- The Android APK workflow is now manual-dispatch only, so development commits do not automatically compile release APKs.

## Android update/signing fix

- Verified the signing certificates of earlier CI APKs: the V1.0.2 and V1.3.0 artifacts were signed with different temporary Android debug certificates.
- Replaced release debug signing with a permanent Pixel Edition signing configuration.
- Release builds now require the four `PIXEL_EDITION_...` GitHub Actions secrets; the workflow fails before APK compilation if they are missing.
- The app ID remains `com.saife48.localdiffusion.pixelized`. The Android build number must keep increasing.
- A one-time uninstall/reinstall is required when moving from an APK signed with an unavailable old key to the new permanent key. Future builds using the same key support ordinary updates.
- The permanent keystore is supplied separately and is never committed to the repository.

# Local Diffusion – Pixel Edition

This file records custom changes made on the `pixel-edition` branch. The upstream `main` branch is kept unchanged.

## Target device

- Google Pixel 7 Pro, Google Tensor G2
- 12 GB RAM, Mali-G710 MP7
- Android 16 / Evolution X
- Existing inference baseline: Cortex-A78 variant

## Implemented

### V1.3.0 — visible previews and generation history
- Replaced the tiny unlabeled preview chevron with a high-contrast, text-labelled **Hide image preview / Show image preview** control.
- Added the same preview control to Text-to-Image, Img2Img, Inpainting, Outpainting, Scribble-to-Image and PhotoMaker. Hiding a preview does not delete its result or interfere with gallery saving.
- Extended local generation history with model filename, negative prompt, steps, CFG, guidance and clip-skip metadata. History detail view can copy the positive prompt, negative prompt or complete generation recipe; older entries remain compatible.
- Added a Generation History screen accessible from each generation screen.
- History keeps a maximum of 30 PNG copies and their prompt, mode, sampler, seed, resolution and timestamp in app-private storage. Users can turn local history off, delete individual entries or clear the complete history.
- Local history is separate from the existing gallery save. It does not upload images or require a cloud account. History storage can be disabled without changing the original gallery-save behavior.
- Added a thermal caution when the highest visible kernel thermal-zone reading is elevated. This is advisory only: sensor types vary and the app does not throttle, pause or modify device settings automatically.

### Background generation while using other apps or locking the screen
- Added an Android foreground service for user-started generation in Text-to-Image, Img2Img, Inpainting, Outpainting, Scribble-to-Image and PhotoMaker.
- Shows an ongoing “Local Diffusion is generating” notification.
- Holds a partial CPU wake lock only while the generation service is active, with a two-hour failsafe timeout.
- Stops the service on generation success, generation/model errors, or generation-screen disposal.
- No root permission is required for background generation.
- This keeps the Flutter process and inference isolate eligible to continue while the app is backgrounded or the display is off. Android can still stop an app under exceptional memory/system conditions; force-stop, app-data clearing, process termination, or a service-start rejection interrupts the work.

### Generated preview visibility
- Added a clearly labelled hide/show control for the generated-image preview across all six generation modes.
- Hiding the preview does not clear the retained image or cancel image saving.
- A new generation automatically shows its result.
- Clearing/resetting app state restores preview visibility.

### Saved generation presets
- Added save/load presets for all six generation modes using separate mode-scoped lists.
- Presets store sampler, CFG, steps, resolution, seed, ETA, guidance, SLG values, clip skip and ControlNet strength.
- Presets are stored in app-private support storage; no extra storage permission is required.
- Prompt and negative prompt text are deliberately excluded.
- Each preset records the model filename as a reminder; loading a preset never changes the currently loaded model.
- Saving a preset with the same name replaces the previous preset of that name.

### Contextual setting help
- Added a reusable information button beside generation and editing settings.
- Tapping the icon expands a short explanation directly below the relevant control.
- Added explanations across Text-to-Image, Img2Img, Inpainting, Scribble-to-Image, Outpainting and PhotoMaker for prompts, sampling, CFG, steps, resolution, seeds, strengths, mask, reference and model options.

### Pixel performance panel and optional KernelSU telemetry
- Refreshes RAM/CPU telemetry approximately every two seconds; protected-file reads are cached for five seconds when root is enabled.
- Reads RAM totals and availability from `/proc/meminfo`.
- Reads active swap totals/usage from `/proc/swaps`.
- Reads zRAM device size and compression statistics from zRAM sysfs when exposed.
- Estimates aggregate and per-core CPU utilization from successive `/proc/stat` samples.
- Reads CPU frequencies where the cpufreq nodes are exposed.
- Attempts to read Mali GPU frequency from devfreq and accessible thermal zones.
- Added an explicit **Use KernelSU root for hidden readings** switch. When enabled, the app requests superuser access and uses a fixed list of read-only shell file reads for protected telemetry. Root denial is shown in the panel; retries are blocked until the switch is toggled off/on.
- Root telemetry does not change CPU/GPU frequencies, governors, zRAM, swap, thermal limits or kernel settings.
- Displays average generation steps per second based on the UI generation stopwatch.
- Added an optional CPU thread-count selector in the model-load dialog. “Auto (original default)” preserves the previous `getCores() * 2` behavior; manual values pass a chosen thread count to the native context. Android still schedules those threads; this is not CPU affinity.

## Known limitations / not yet implemented

- Android may restrict individual procfs and sysfs files. Use the explicit KernelSU switch for the additional fixed read-only telemetry attempt; the root manager must grant access to this app.
- GPU utilization is not yet exposed. A Mali frequency reading is not the same as GPU utilization.
- Cloud backup is not included in V1.3.0. MEGA is the current integration candidate, but sign-in, client-side encryption, secure session persistence, upload queue and Wi-Fi/data controls must be implemented and tested before any cloud upload is enabled.
- Temperature labels are kernel thermal-zone names and may not map cleanly to CPU/GPU package temperatures.
- CPU utilization is observational only. CPU affinity, governors, frequencies, GPU clocks and thermal limits are not changed.
- The configurable thread-count option passes `n_threads` to the existing native context initializer. Its effect must be benchmarked on-device; more threads are not guaranteed to be faster.
- This repository contains prebuilt ARM64 native shared libraries under `android/app/src/main/jniLibs/arm64-v8a`. No native C++ engine source/build tree was found in the checked repository paths, so Tensor G2-specific native compiler or Vulkan changes are not included yet.
- Root telemetry, background generation and the foreground service still require on-device validation on the Pixel 7 Pro, including checking KernelSU authorization, screen-off continuation, service notification, wake-lock release and battery/thermal behavior.

## Validation status

- Current release target: **V1.3.0**. Android's internal monotonically increasing build number is stored separately in `pubspec.yaml`; it is intentionally omitted from the user-facing version name and APK filename.
- Release source changes are committed to `pixel-edition`; `main` remains untouched.
- The preceding V1.0.3+4 ARM64 build and APK ZIP integrity check passed. That older artifact does not include the V1.3.0 additions.
- V1.3.0 still requires a fresh Actions build and Pixel 7 Pro runtime testing. Do not treat cloud backup, performance gains, Tensor G2 tuning or GPU acceleration as implemented/validated.


## 2026-12-29 — CPU topology detection correction

- Replaced the legacy native physical-core estimate as the primary worker ceiling with Android's read-only `/proc/self/status` `Cpus_allowed_list`.
- Added device-possible CPU IDs, OS-online CPU IDs, Dart runtime execution units and the legacy native estimate as separate diagnostics in Pixel Edition Settings.
- The worker ceiling now follows the CPUs currently allowed to the app when procfs is readable; the legacy native estimate remains diagnostic-only because Android topology visibility can make that estimate incomplete.
- No CPU affinity, clocks, voltage, governors, kernel parameters or system scheduling policy are changed.
- Device-side confirmation and performance benchmarking remain pending.


## 2026-12-29 — V2 live preview and Vulkan upscaler routing

- Added an optional Native V2 live sampling preview. The app requests a lightweight intermediate latent projection every four sampling steps and copies borrowed native preview tensors before returning from the progress callback.
- Added a Pixel Edition setting to disable live previews when their extra callback, memory and rendering overhead is unwanted. Legacy backends continue to show progress only.
- Connected the standalone upscaler page to the selected Native V2 CPU/Vulkan backend when the experimental engine is selected. The Legacy CPU route remains available when a legacy backend is selected.
- V2 upscaling now uses the upscaler model's actual native scale and a conservative 128-pixel tile size; the previous UI hardcoded 4× regardless of model metadata.
- This is an integration checkpoint, not a speed or quality claim. Pixel-side Vulkan compatibility, thermal behavior, actual upscale time and output quality still need testing.


## V1.5.8 — Tensor G2 image-generation offload experiment

- Added an experimental GGML custom-kernel hook for large SiLU activations in the V2 denoiser path.
- The kernel explicitly selects the NNAPI device named `google-edgetpu`; it never compiles against `nnapi-reference`.
- Reports selected calls, compiled plans, TPU executions, CPU fallbacks, failures, processed elements and timing after each V2 text-to-image generation.
- If the TPU does not support a dtype/shape or execution fails, the operation is calculated on CPU to preserve generation correctness.
- This first experiment does not yet offload attention, matrix multiplication, normalization, text encoding or VAE operations.


### V1.5.8 build-fix follow-up

- Corrected the V2 native NDK API target to Android API 29, required by NNAPI explicit-device APIs.
- Raised only the experimental V2 loader minimum to API 29; older Android versions retain the existing Legacy CPU route.
- Registered the NNAPI SiLU extension on every GGML backend device, including Vulkan, so the actual denoiser compute backend can select the offload kernel.
