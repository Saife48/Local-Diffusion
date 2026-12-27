# Local Diffusion – Pixel Edition

This file records custom changes made on the `pixel-edition` branch. The upstream `main` branch is kept unchanged.

## Target device

- Google Pixel 7 Pro, Google Tensor G2
- 12 GB RAM, Mali-G710 MP7
- Android 16 / Evolution X
- Existing inference baseline: Cortex-A78 variant

## Implemented

### Generated preview visibility
- Added a hide/show control for the generated-image preview.
- Hiding the preview does not clear the retained image widget or cancel image saving.
- A new generation automatically shows its result.
- Clearing/resetting app state restores preview visibility.

### Contextual setting help
- Added a reusable information button beside generation and editing settings.
- Tapping the icon expands a short explanation directly below the relevant control.
- Added explanations across Text-to-Image, Img2Img, Inpainting, Scribble-to-Image, Outpainting and PhotoMaker for prompts, sampling, CFG, steps, resolution, seeds, strengths, mask, reference and model options.

### Read-only Pixel performance panel
- Refreshes approximately every two seconds while the main screen is alive.
- Reads RAM totals and availability from `/proc/meminfo`.
- Reads active swap totals/usage from `/proc/swaps`.
- Reads zRAM disk size and compression statistics when exposed in sysfs.
- Estimates aggregate and per-core CPU utilization from successive `/proc/stat` samples.
- Reads CPU frequencies where Android exposes the relevant cpufreq nodes.
- Attempts to read Mali GPU frequency from devfreq.
- Attempts to read accessible thermal zones.
- Displays average generation steps per second based on the UI generation stopwatch.
- Added an optional CPU thread-count selector in the model-load dialog. “Auto (original default)” preserves the previous `getCores() * 2` behavior; manual values pass a chosen thread count to the native context. Android still schedules those threads; this is not CPU affinity.

## Known limitations / not yet implemented

- Android may restrict individual procfs and sysfs files. Unavailable readings are shown as unavailable; the monitor does not request root.
- GPU utilization is not yet exposed. A Mali frequency reading is not the same as GPU utilization.
- Temperature labels are kernel thermal-zone names and may not map cleanly to CPU/GPU package temperatures.
- CPU utilization is observational only. CPU affinity, governors, frequencies, GPU clocks and thermal limits are not changed.
- The configurable thread-count option passes `n_threads` to the existing native context initializer. Its effect must be benchmarked on-device; more threads are not guaranteed to be faster.
- This repository contains prebuilt ARM64 native shared libraries under `android/app/src/main/jniLibs/arm64-v8a`. No native C++ engine source/build tree was found in the checked repository paths, so Tensor G2-specific native compiler or Vulkan changes are not included yet.
- The new monitor, preview control, CPU thread selector and contextual help UI require compilation and on-device testing on the Pixel 7 Pro.

## Validation status

- Source changes are committed to `pixel-edition`.
- GitHub Actions workflow added for an ARM64 release APK.
- An earlier ARM64 baseline APK build succeeded (Actions run 52104755607). The later help-system changes are being validated in a new build and are not considered tested until that run succeeds.
